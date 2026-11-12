# The bar across the top of every signed-in page but the terminal
class AppHeaderComponent < ViewComponent::Base
  THEME_CHOICES = [["Auto", "auto"], ["Light", "light"], ["Dark", "dark"]]

  def initialize(user:, emulator:, theme:)
    @user, @emulator, @theme = user, emulator, theme
  end

  def initials
    @user.display_name.split.filter_map { |word| word[0] if word.match?(/\A\p{L}/) }.first(2).join.upcase
  end
end
