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

  # The icon of each of the menu's buttons
  MENU_ICONS = {search: :magnifying_glass, settings: :cog_6_tooth, models: :cube, connectors: :link, sign_out: :arrow_right_start_on_rectangle}.freeze

  # A button's content: the icon on the left, the label centered in the rest
  def menu_item(item, label)
    icon(MENU_ICONS.fetch(item), class: "size-4 shrink-0") + tag.span(label, class: "flex-1 text-center")
  end

  def deploy_status = DeployStatus.current

  def initials
    @user.display_name.split.filter_map { |word| word[0] if word.match?(/\A\p{L}/) }.first(2).join.upcase
  end
end
