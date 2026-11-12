# The bar across the top of every signed-in page but the terminal
class AppHeaderComponent < ViewComponent::Base
  def initialize(user:, emulator:)
    @user, @emulator = user, emulator
  end
end
