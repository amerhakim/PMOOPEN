require "spec_helper"

# The server sends script-src-attr 'none', so an inline handler such as onchange="..." is silently ignored by the
# browser. Controls of these views say what they do in a data attribute (see purchase_orders/_live).
RSpec.describe "views of the module" do
  it "have no inline event handler attributes" do
    views = Dir[VendorManagement::Engine.root.join("app/views/**/*.erb")]
    offenders = views.select { |path| File.read(path).match?(/\son(change|click|input|submit|keyup|keydown|blur|focus)\s*=/i) }

    expect(offenders).to be_empty
  end
end
