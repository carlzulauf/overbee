require "rails_helper"

RSpec.describe Icons do
  def svg(...) = Nokogiri::HTML5.fragment(described_class.svg(...)).at_css("svg")

  it "draws each icon as one path in its box, hidden from screen readers" do
    described_class.names.each do |name|
      drawn = svg(name)
      expect(drawn.css("path").size).to eq(1), name.to_s
      expect(drawn["aria-hidden"]).to eq("true")
      expect(drawn["viewBox"]).to eq(name.in?(%i[rbbot project]) ? "0 0 16 16" : "0 0 24 24")
    end
  end

  it "draws every outline icon with the same stroke, and the rest filled" do
    expect(described_class.names.map { svg(it)["stroke-width"] }.compact.uniq).to eq([described_class::STROKE_WIDTH])
    expect(svg(:play)).to have_attributes(attributes: include("fill")).and(satisfy { it["fill"] == "currentColor" && it["stroke"].nil? })
    expect(svg(:project).at_css("path")["fill-rule"]).to eq("evenodd")
  end

  it "is size-4 unless it's given a class, or none, and takes other attributes" do
    expect(svg(:check)["class"]).to eq("size-4")
    expect(svg(:check, class: "size-5 opacity-50")["class"]).to eq("size-5 opacity-50")
    expect(svg(:check, class: nil)["class"]).to be_nil
    expect(svg(:rbbot, class: nil, width: 16)["width"]).to eq("16")
  end

  it "says which icon it doesn't have" do
    expect { described_class.svg(:checkmark) }.to raise_error(ArgumentError, /checkmark/)
  end

  it "is how the app draws its icons, rather than svgs of their own" do
    drawn_by_hand = Dir.glob(Rails.root.join("app/{views,components,helpers,javascript}/**/*.{erb,rb,js}")).filter_map do |file|
      # The architecture page's diagrams, and the header's artwork, which aren't icons
      next if file.include?("/architecture/") || file.end_with?("app_header_component.rb")
      source = File.read(file)
      source = source.gsub(/^\s*def self\.svg.*?^  end$/m, "") if file.end_with?("components/icons.rb")
      file.delete_prefix("#{Rails.root}/") if source.match?(/<svg\b|tag\.svg\b/)
    end
    expect(drawn_by_hand).to be_empty
  end
end

RSpec.describe IconHelper, type: :helper do
  it "draws overbee's icons in views" do
    expect(helper.icon(:plus, class: "size-5")).to eq(Icons.svg(:plus, class: "size-5"))
  end
end
