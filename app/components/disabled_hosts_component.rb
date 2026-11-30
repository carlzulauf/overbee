# Disabled machines, collapsed after the enabled ones, each with buttons to
# enable or delete it. Overbee doesn't ask them for anything.
class DisabledHostsComponent < ApplicationComponent
  def initialize(hosts:)
    @hosts = hosts
  end

  def render?
    @hosts.any?
  end
end
