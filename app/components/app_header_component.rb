# The bar across the top of every signed-in page but the terminal
class AppHeaderComponent < ViewComponent::Base
  THEME_CHOICES = [["Auto", "auto"], ["Light", "light"], ["Dark", "dark"]]

  # A right-side-up take on underbee's background bee, faint behind the bar's contents. Its top
  # wing just clips at the top of the window, and its abdomen hangs a little below the bar.
  BEE = Rails.root.join("app/assets/images/bee.svg").read
    .sub("<svg ", '<svg aria-hidden="true" class="pointer-events-none absolute -top-1 left-1/2 -z-10 h-[4.75rem] -translate-x-1/2 text-base-content/10" ')
    .html_safe

  def initialize(user:, emulator:, theme:)
    @user, @emulator, @theme = user, emulator, theme
  end

  def bee = BEE

  def initials
    @user.display_name.split.filter_map { |word| word[0] if word.match?(/\A\p{L}/) }.first(2).join.upcase
  end
end
