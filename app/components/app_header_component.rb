# The bar across the top of every signed-in page but the terminal
class AppHeaderComponent < ViewComponent::Base
  THEME_CHOICES = [["Auto", "auto"], ["Light", "light"], ["Dark", "dark"]]
  MENU_ID = "account-menu"

  # A right-side-up take on underbee's background bee, in the middle of the bar and linking home
  # like the title. Its top wing just clips at the top of the window, and its abdomen hangs a
  # little below the bar.
  BEE = Rails.root.join("app/assets/images/bee.svg").read
    .sub("<svg ", '<svg aria-hidden="true" class="block h-[4.5125rem]" ')
    .html_safe

  def initialize(user:, emulator:, theme:)
    @user, @emulator, @theme = user, emulator, theme
  end

  def bee
    link_to BEE, root_path, aria: { label: "Overbee" },
      class: "absolute -top-1 left-1/2 z-10 -translate-x-1/2 text-primary opacity-50"
  end

  def initials
    @user.display_name.split.filter_map { |word| word[0] if word.match?(/\A\p{L}/) }.first(2).join.upcase
  end
end
