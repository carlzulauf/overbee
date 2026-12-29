require "rails_helper"

RSpec.describe Script do
  def script(source, stdout: "", tool: "execute_ruby", **attributes)
    Script.create!(tool:, status: "ran", source:, source_run: source, stdout:, exit_status: 0, host_name: "local", directory: "/tmp", **attributes)
  end

  it "reads its lint result back" do
    lint = Rbbot::Lint.check("x = 'a'\nputs x\n")
    expect(script("puts 1", lint: lint.to_h).reload.lint_result).to eq(lint)
  end
end
