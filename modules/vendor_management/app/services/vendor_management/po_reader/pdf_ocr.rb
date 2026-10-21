require "open3"
require "tmpdir"
require "timeout"

module VendorManagement
  module PoReader
    # PDF -> text. Born-digital PDFs give their own text; scanned ones (the
    # usual signed + stamped POs) are OCR'd with tesseract in a layout-preserving
    # mode so table columns stay on one line.
    #
    # A scan is a picture inside the PDF, so the picture is taken out as it is
    # (pdfimages: milliseconds) instead of being drawn again at a higher
    # resolution (pdftoppm: 10-40 seconds per file on this server). Word
    # positions are scaled back to the 400 dpi space the table readers use.
    class PdfOcr
      class Error < StandardError; end

      MAX_PAGES = 8
      PARALLEL_PAGES = 4
      TEXT_PAGES = 40 # a text layer costs nothing to read; only scans are limited to MAX_PAGES
      REFERENCE_DPI = 400 # the coordinate space the table readers were written for
      RENDER_DPI = (ENV["PO_OCR_OLD"] == "1" ? 400 : 300) # used only when a page is not one plain picture
      SKEW_LIMIT = 0.5 # degrees; below this the page is read as it is
      MIN_TEXT_LAYER = 200
      PICTURE_EXTENSIONS = %w[jpg jpeg png tif tiff pbm pgm ppm].freeze
      Result = Struct.new(:text, :tsv_pages)

      def initialize(bytes)
        @bytes = bytes
      end

      def call
        Dir.mktmpdir("po_ai") do |dir|
          path = File.join(dir, "in.pdf")
          File.binwrite(path, @bytes)

          embedded = run("pdftotext", "-layout", "-l", TEXT_PAGES.to_s, path, "-").strip
          return Result.new(embedded, []) if embedded.length >= MIN_TEXT_LAYER

          pages = page_pictures(path, dir)
          raise Error, "The PDF has no pages to read" if pages.empty?

          # pages are read side by side; the cores are shared out between them
          threads = [4 / [pages.size, PARALLEL_PAGES].min, 1].max
          results = pages.each_slice(PARALLEL_PAGES).flat_map do |batch|
            batch.map { |(file, ppi)| Thread.new { ocr_page(file, ppi, threads) } }.map(&:value)
          end
          texts = results.each_with_index.map { |(text, _tsv), index| "=== PAGE #{index + 1} ===\n#{text}" }
          Result.new(texts.join("\n\n"), results.map(&:last))
        end
      end

      private

      # => [[picture file, its resolution in dpi], ...] one per page, in page order
      def page_pictures(path, dir)
        (ENV["PO_OCR_OLD"] == "1" ? nil : extracted_pictures(path, dir)) || rendered_pages(path, dir)
      end

      # A scanned PO is one big picture per page: take the pictures out unchanged.
      def extracted_pictures(path, dir)
        listing = run("pdfimages", "-list", "-l", MAX_PAGES.to_s, path).lines.drop(2).filter_map do |l|
          f = l.split
          next unless f.size >= 14 && f[2] == "image"

          { page: f[0].to_i, num: f[1].to_i, width: f[3].to_i, height: f[4].to_i, ppi: f[12].to_f }
        end
        by_page = listing.group_by { |i| i[:page] }.transform_values { |imgs| imgs.max_by { |i| i[:width] * i[:height] } }
        page_count = [page_total(path), MAX_PAGES].min
        return nil if page_count.zero? || (1..page_count).any? do |n|
          by_page[n].nil? || by_page[n][:width] < 1000 || by_page[n][:ppi] < 100
        end

        run("pdfimages", "-all", "-l", MAX_PAGES.to_s, path, File.join(dir, "pic"))
        (1..page_count).map do |n|
          file = Dir.glob(File.join(dir, format("pic-%03d.*", by_page[n][:num]))).first
          return nil unless file && PICTURE_EXTENSIONS.include?(File.extname(file).delete(".").downcase)

          [file, by_page[n][:ppi]]
        end
      rescue Error
        nil
      end

      def rendered_pages(path, dir)
        count = [page_total(path), MAX_PAGES].min
        (1..count).map do |n|
          Thread.new do
            base = File.join(dir, "pg#{n}")
            run("pdftoppm", "-r", RENDER_DPI.to_s, "-gray", "-png", "-f", n.to_s, "-l", n.to_s, "-singlefile", path, base)
            ["#{base}.png", RENDER_DPI.to_f]
          end
        end.map(&:value)
      end

      def page_total(path)
        run("pdfinfo", path)[/^Pages:\s+(\d+)/, 1].to_i
      end

      def ocr_page(picture, ppi, threads)
        source = prepared(picture, ppi)
        ppi = [ppi, REFERENCE_DPI].max # a smaller picture is enlarged to REFERENCE_DPI in prepared
        base = picture.sub(/\.\w+\z/, "_ocr")
        run("tesseract", source, base, "--psm", "4", "--dpi", ppi.round.to_s, "-l", "eng", "-c", "preserve_interword_spaces=1", "txt", "tsv",
            env: { "OMP_THREAD_LIMIT" => threads.to_s })
        tsv = File.read("#{base}.tsv")
        [File.read("#{base}.txt"), at_reference_scale(refine_table(source, tsv, base, ppi, threads), ppi)]
      end

      # Enlarged to REFERENCE_DPI (small print reads much better that way) with the contrast
      # stretched; a page that is visibly tilted is straightened first (rare, and slow).
      def prepared(picture, ppi)
        out = picture.sub(/\.\w+\z/, "_c.pgm")
        angle = skew_angle(picture)
        args = angle.abs >= SKEW_LIMIT || ENV["PO_OCR_OLD"] == "1" ? ["-deskew", "40%"] : []
        args += ["-resize", "#{(REFERENCE_DPI * 100.0 / ppi).round(1)}%"] if ppi < REFERENCE_DPI - 1
        system_quiet("convert", picture, "-colorspace", "Gray", *args, "-level", "15%,85%", out) ? out : picture
      end

      def skew_angle(picture)
        out, _err, status = Timeout.timeout(60) do
          Open3.capture3("convert", picture, "-resize", "25%", "-deskew", "40%", "-format", "%[deskew:angle]", "info:")
        end
        status.success? ? out.to_f : 0.0
      rescue StandardError
        0.0
      end

      # Word positions are reported in the picture's own pixels; the readers expect REFERENCE_DPI.
      def at_reference_scale(tsv, ppi)
        factor = REFERENCE_DPI / ppi
        return tsv if (factor - 1).abs < 0.01

        tsv.lines.map do |line|
          f = line.chomp.split("\t", -1)
          next line unless f[0] == "5" && f.size >= 12

          (6..9).each { |i| f[i] = (f[i].to_i * factor).round.to_s }
          f.join("\t") + "\n"
        end.join
      end

      # Read on its own, the items table comes out clearer than inside the whole page (the
      # page layout analysis mixes small text in tight cells with the ruled lines). The
      # table region is cut out, read again, and its words replace the page's words in
      # that region. Anything unexpected falls back to the page's own reading.
      # Distances below are written for REFERENCE_DPI and scaled to the picture's resolution.
      def refine_table(source, tsv, base, ppi, threads)
        px = ->(n) { (n * ppi / REFERENCE_DPI).round }
        rows = tsv.lines.drop(1).map { |l| l.chomp.split("\t", -1) }.select { |f| f[0] == "5" && f.size >= 12 }
        lines = rows.group_by { |f| f[2, 3] }.values
        header = lines.find { |ws| (j = ws.map { |f| f[11] }.join(" ")).match?(/Description|Scope/i) && j.match?(/Price|Total/i) }
        return tsv unless header

        top = header.map { |f| f[7].to_i }.min - px.call(40)
        header_y = header.map { |f| f[7].to_i }.min
        stop = lines.select do |ws|
          ws.map { |f| f[7].to_i }.min > header_y + px.call(60) && ws.map do |f|
            f[11]
          end.join(" ").match?(/Sub\s*-?\s*total|\d\s*%\s*VAT|Total\s+Amount|Amount\s+in\s+Words|Payment\s+Terms/i)
        end
                    .map { |ws| ws.map { |f| f[7].to_i }.min }.min
        return tsv unless stop

        height = stop - top + px.call(20)
        return tsv if top.negative? || height < px.call(150)

        crop = base.sub(/_ocr\z/, "_table.pgm")
        return tsv unless system_quiet("convert", source, "-crop", "100%x#{height}+0+#{top}", "+repage", crop)

        crop_base = crop.sub(/\.pgm\z/, "_ocr")
        run("tesseract", crop, crop_base, "--psm", "4", "--dpi", ppi.round.to_s, "-l", "eng", "-c", "preserve_interword_spaces=1", "tsv",
            env: { "OMP_THREAD_LIMIT" => threads.to_s })
        crop_rows = File.read("#{crop_base}.tsv").lines.drop(1).map do |l|
          l.chomp.split("\t", -1)
        end.select { |f| f[0] == "5" && f.size >= 12 }
        return tsv if crop_rows.none? { |f| f[11].to_s.strip.length > 1 }

        # only the text columns (part number, description) are taken from the second reading; the
        # ruled lines and the numbers (quantity, prices) stay as the page reading found them
        amounts_x = header.select { |f| f[11].to_s.match?(/\A(Qty|Quantity|Unit|Price|Total)\z/i) }.map { |f| f[6].to_i }.min
        return tsv unless amounts_x

        text_limit = amounts_x - px.call(300)
        crop_rows.each do |f|
          f[7] = (f[7].to_i + top).to_s     # back to page coordinates
          f[2] = (f[2].to_i + 1000).to_s    # keep the crop's text lines apart from the page's
        end
        in_region = ->(f) { f[7].to_i >= top && f[7].to_i < top + height }
        kept = rows.reject { |f| in_region.call(f) && f[11].to_s.strip.length.positive? && f[6].to_i < text_limit }
        text = crop_rows.select { |f| f[11].to_s.strip.length.positive? && f[6].to_i < text_limit }
        # the numbers stay, but join the text line they sit on, so that a row is still one line
        kept.each do |f|
          next unless in_region.call(f) && f[11].to_s.strip.length.positive?

          mate = crop_rows.select do |c|
            c[11].to_s.strip.length.positive? && (c[7].to_i - f[7].to_i).abs <= px.call(18)
          end.min_by { |c| (c[7].to_i - f[7].to_i).abs }
          if mate
            f[2] = mate[2]
            f[3] = mate[3]
            f[4] = mate[4]
          end
        end
        ([tsv.lines.first.chomp] + (kept + text).map { |f| f.join("\t") }).join("\n")
      rescue StandardError, Error
        tsv
      end

      def system_quiet(*cmd)
        _out, _err, status = Timeout.timeout(120) { Open3.capture3(*cmd) }
        status.success?
      rescue StandardError
        false
      end

      def run(*cmd, env: {})
        out, err, status = Timeout.timeout(300) { Open3.capture3(env, *cmd) }
        raise Error, "#{cmd.first} failed: #{err.to_s.strip.truncate(120)}" unless status.success?

        out
      rescue Errno::ENOENT
        raise Error, "#{cmd.first} is not installed on this server"
      rescue Timeout::Error
        raise Error, "#{cmd.first} took too long"
      end
    end
  end
end
