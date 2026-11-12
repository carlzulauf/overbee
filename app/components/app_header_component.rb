# The bar across the top of every signed-in page but the terminal
class AppHeaderComponent < ViewComponent::Base
  def initialize(user:, emulator:)
    @user, @emulator = user, emulator
  end

  def initials
    @user.display_name.split.filter_map { |word| word[0] if word.match?(/\A\p{L}/) }.first(2).join.upcase
  end
end
