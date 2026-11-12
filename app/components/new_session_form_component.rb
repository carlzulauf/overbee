# Starts a tmux session, on a host picked from a menu when there's more than one
class NewSessionFormComponent < ViewComponent::Base
  def initialize(hosts:)
    @hosts = hosts
  end

  def many_hosts?
    @hosts.many?
  end

  # minmax(0,1fr) lets the text fields shrink below their intrinsic width instead of overflowing
  def columns
    many_hosts? ? "sm:grid-cols-[auto_minmax(0,1fr)_minmax(0,1fr)_auto]" : "sm:grid-cols-[minmax(0,1fr)_minmax(0,1fr)_auto]"
  end

  def text_options(label)
    { autocapitalize: "off", autocorrect: "off", spellcheck: false, aria: { label: label }, class: "input w-full" }
  end
end
