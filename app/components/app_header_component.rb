# The bar across the top of every signed-in page but the terminal, with a
# logo in the middle and a title on the left, both linking home, or to href
# when a page gives one. Overbee's pages have the bee, rbbot's its own logo,
# and a project's page a honeycomb cell.
class AppHeaderComponent < ApplicationComponent
  MENU_ID = "account-menu"

  def self.logo(file, classes)
    Rails.root.join("app/assets/images/#{file}").read
      .sub("<svg ", %(<svg aria-hidden="true" class="#{classes}" ))
      .html_safe
  end

  # The markup of each logo, and where it sits
  LOGOS = {
    # A right-side-up take on underbee's background bee. Its top wing just
    # clips at the top of the window, and its abdomen hangs a little below
    # the bar.
    bee: [logo("bee.svg", "block h-[4.5125rem]"), "absolute -top-1 left-1/2 z-10 -translate-x-1/2"],
    # Inside the bar, as its detail wants room
    rbbot: [logo("rbbot.svg", "block size-12"), "absolute top-1/2 left-1/2 z-10 -translate-1/2"],
    # A project's landing page: a honeycomb cell with its folder
    project: [logo("project.svg", "block size-12"), "absolute top-1/2 left-1/2 z-10 -translate-1/2"]
  }

  # The logo links to href and is named title, unless the page gives it a
  # place and name of its own, as rbbot's and a project's pages do
  def initialize(user:, theme:, logo: :bee, title: "Overbee", href: nil, logo_href: nil, logo_label: nil)
    @user, @theme = user, theme
    @logo, @title, @href = logo, title, href
    @logo_href, @logo_label = logo_href, logo_label
  end

  def href
    @href || root_path
  end

  def logo
    svg, classes = LOGOS.fetch(@logo)
    link_to svg, @logo_href || href, aria: {label: @logo_label || @title}, class: classes
  end

  # Heroicons' cog, cube and arrow out of a door, for the menu's buttons
  MENU_ICONS = {
    settings: "M9.594 3.94c.09-.542.56-.94 1.11-.94h2.593c.55 0 1.02.398 1.11.94l.213 1.281c.063.374.313.686.645.87.074.04.147.083.22.127.325.196.72.257 1.075.124l1.217-.456a1.125 1.125 0 0 1 1.37.49l1.296 2.247a1.125 1.125 0 0 1-.26 1.431l-1.003.827c-.293.241-.438.613-.43.992a7.723 7.723 0 0 1 0 .255c-.008.378.137.75.43.991l1.004.827c.424.35.534.955.26 1.43l-1.298 2.247a1.125 1.125 0 0 1-1.369.491l-1.217-.456c-.355-.133-.75-.072-1.076.124a6.47 6.47 0 0 1-.22.128c-.331.183-.581.495-.644.869l-.213 1.281c-.09.543-.56.94-1.11.94h-2.594c-.55 0-1.019-.398-1.11-.94l-.213-1.281c-.062-.374-.312-.686-.644-.87a6.52 6.52 0 0 1-.22-.127c-.325-.196-.72-.257-1.076-.124l-1.217.456a1.125 1.125 0 0 1-1.369-.49l-1.297-2.247a1.125 1.125 0 0 1 .26-1.431l1.004-.827c.292-.24.437-.613.43-.991a6.932 6.932 0 0 1 0-.255c.007-.38-.138-.751-.43-.992l-1.004-.827a1.125 1.125 0 0 1-.26-1.43l1.297-2.247a1.125 1.125 0 0 1 1.37-.491l1.216.456c.356.133.751.072 1.076-.124.072-.044.146-.086.22-.128.332-.183.582-.495.644-.869l.214-1.28Z M15 12a3 3 0 1 1-6 0 3 3 0 0 1 6 0Z",
    models: "m21 7.5-9-5.25L3 7.5m18 0-9 5.25m9-5.25v9l-9 5.25M3 7.5l9 5.25M3 7.5v9l9 5.25m0-9v9",
    sign_out: "M15.75 9V5.25A2.25 2.25 0 0 0 13.5 3h-6a2.25 2.25 0 0 0-2.25 2.25v13.5A2.25 2.25 0 0 0 7.5 21h6a2.25 2.25 0 0 0 2.25-2.25V15m3 0 3-3m0 0-3-3m3 3H9"
  }

  # A button's content: the icon on the left, the label centered in the rest
  def menu_item(icon, label)
    svg = tag.svg(tag.path(d: MENU_ICONS.fetch(icon)), class: "size-4 shrink-0", viewBox: "0 0 24 24", fill: "none",
      stroke: "currentColor", "stroke-width": "1.75", "stroke-linecap": "round", "stroke-linejoin": "round", "aria-hidden": "true")
    svg + tag.span(label, class: "flex-1 text-center")
  end

  def initials
    @user.display_name.split.filter_map { |word| word[0] if word.match?(/\A\p{L}/) }.first(2).join.upcase
  end
end
