# Pin npm packages by running ./bin/importmap

pin "application"
pin "shortcuts"
pin "desktop"
pin "notifications"
pin "markup"
pin "saved_input"
pin "@hotwired/turbo-rails", to: "turbo.min.js"
pin "@hotwired/stimulus", to: "stimulus.min.js"
pin "@hotwired/stimulus-loading", to: "stimulus-loading.js"
pin_all_from "app/javascript/controllers", under: "controllers"
pin_all_from "app/javascript/terminal", under: "terminal"

# Each emulator pins its own adapter and vendored code. See emulators/.
Dir[Rails.root.join("emulators/*/importmap.rb")].sort.each { |path| draw path }
