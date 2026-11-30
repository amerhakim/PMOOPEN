require "spec_helper"

RSpec.describe FileDelivery do
  let(:host) do
    Class.new do
      include FileDelivery

      attr_reader :sent, :params, :response

      def initialize(params)
        @params = params
        @response = Struct.new(:headers).new({})
      end

      def send_data(data, **options)
        @sent = { data:, **options }
      end

      def deliver(data, filename, content_type)
        send_stored_file(data, filename, content_type)
      end
    end
  end

  def deliver(filename, params: {}, claimed: "text/html")
    controller = host.new(params)
    controller.deliver("bytes", filename, claimed)
    controller
  end

  it "opens a PDF in the tab when asked, as a PDF whatever the uploader claimed" do
    sent = deliver("a.pdf", params: { inline: "1" }).sent
    expect(sent).to include(type: "application/pdf", disposition: "inline")
  end

  it "opens a picture in the tab with the type of its extension" do
    expect(deliver("p.JPG", params: { inline: "1" }, claimed: "image/svg+xml").sent).to include(type: "image/jpeg", disposition: "inline")
  end

  it "downloads when not asked for inline" do
    expect(deliver("a.pdf").sent).to include(disposition: "attachment")
  end

  it "downloads what a browser cannot show, even when asked for inline" do
    expect(deliver("w.docx", params: { inline: "1" }).sent).to include(disposition: "attachment")
    expect(deliver("t.tiff", params: { inline: "1" }).sent).to include(disposition: "attachment")
  end

  it "stops the browser from guessing another type" do
    expect(deliver("a.pdf", params: { inline: "1" }).response.headers["X-Content-Type-Options"]).to eq("nosniff")
  end
end
