# How to sign a Claude server's config directory in: the command to run in a
# terminal on the machine overbee runs on, ready to copy. Signing in is
# Anthropic's own flow, in claude, so overbee has no button for it.
class ClaudeLoginComponent < ViewComponent::Base
  def initialize(server:)
    @server = server
  end

  def render?
    @server.login_command.present?
  end

  def call
    tag.div(class: "space-y-1") do
      safe_join([
        tag.p(class: "whitespace-normal") do
          safe_join(["Sign in by running this in ", link_to("a terminal", helpers.root_path, class: "link"), " on #{machine}, then try again:"])
        end,
        tag.div(class: "mockup-code text-xs") do
          tag.pre(tag.code(@server.login_command, class: "select-all"), data: { prefix: "$" }, class: "whitespace-pre-wrap break-all")
        end,
      ])
    end
  end

  private

  # The local host, by the name the dashboard knows it by
  def machine
    Host.enabled.find_by(ssh: nil)&.name || "this machine"
  end
end
