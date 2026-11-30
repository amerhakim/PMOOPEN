# Sends a file kept in the database. A click on a file name asks for it with inline=1: what a browser can show on its
# own (PDF and the common picture formats) opens in the tab, everything else downloads. The download button asks
# without it and always downloads. An inline file is served with the type its extension says, never the one the
# uploader's browser claimed, and nosniff keeps the browser from guessing another.
module FileDelivery
  VIEWABLE = {
    ".pdf" => "application/pdf", ".png" => "image/png", ".jpg" => "image/jpeg", ".jpeg" => "image/jpeg",
    ".gif" => "image/gif", ".webp" => "image/webp"
  }.freeze

  private

  def send_stored_file(data, filename, content_type)
    viewable = VIEWABLE[File.extname(filename.to_s).downcase]
    inline = viewable.present? && params[:inline] == "1"
    response.headers["X-Content-Type-Options"] = "nosniff"
    send_data data, filename:, type: (inline ? viewable : content_type.presence || "application/octet-stream"),
                    disposition: inline ? "inline" : "attachment"
  end
end
