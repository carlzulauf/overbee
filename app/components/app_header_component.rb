# The bar across the top of every signed-in page but the terminal, with a
# logo in the middle and a title on the left, both linking home, or to href
# when a page gives one. Overbee's pages have the bee, and rbbot's its own logo.
class AppHeaderComponent < ViewComponent::Base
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

  def initialize(user:, theme:, logo: :bee, title: "Overbee", href: nil)
    @user, @theme = user, theme
    @logo, @title, @href = logo, title, href
  end

  def href
    @href || root_path
  end

  def logo
    svg, classes = LOGOS.fetch(@logo)
    link_to svg, href, aria: {label: @title}, class: classes
  end

  def initials
    @user.display_name.split.filter_map { |word| word[0] if word.match?(/\A\p{L}/) }.first(2).join.upcase
  end
end
