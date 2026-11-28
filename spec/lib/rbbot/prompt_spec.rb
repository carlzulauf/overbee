require "rails_helper"

RSpec.describe Rbbot::Prompt do
  let(:context) { Rbbot::Context.new(host: hosts(:local), directory: "/src/app") }

  def render(template) = described_class.new(context).render(template)

  it "names tools as the model's given them" do
    expect(render("Use <%= tool(:read_file) %>.")).to eq("Use read_file.")
    context.claude = true
    expect(render("Use <%= tool(:read_file) %>.")).to eq("Use mcp__rbbot__read_file.")
  end

  it "keeps a part to the models it's for, leaving no blank line where it's left out" do
    template = "First\n<%- if context.claude? -%>\nOnly Claude\n<%- end -%>\n<%- if context.images? -%>\nImages\n<%- end -%>\nLast\n"
    expect(render(template)).to eq("First\nLast\n")
    context.claude = true
    expect(render(template)).to eq("First\nOnly Claude\nLast\n")
  end

  it "won't name a tool that isn't there" do
    expect { render("<%= tool(:read_files) %>") }.to raise_error(ArgumentError, /no tool named :read_files/)
  end

  it "names tools as they are without a context" do
    expect(described_class.new(nil).render("<%= tool(:edit_file) %>")).to eq("edit_file")
  end
end
