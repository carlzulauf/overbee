# The on-screen keys a phone keyboard lacks, under the terminal
class KeyBarComponent < ViewComponent::Base
  Key = Data.define(:label, :aria, :data)

  KEYS = [
    Key.new("Esc", nil, { action: "terminal#key", terminal_key_param: "esc" }),
    Key.new("Ctrl", nil, { terminal_target: "ctrl", action: "terminal#toggleModifier", terminal_modifier_param: "ctrl" }),
    Key.new("Alt", nil, { terminal_target: "alt", action: "terminal#toggleModifier", terminal_modifier_param: "alt" }),
    Key.new("Tab", nil, { action: "terminal#key", terminal_key_param: "tab" }),
    Key.new("`", nil, { action: "terminal#key", terminal_key_param: "prefix" }),
    Key.new("←", "Left", { action: "terminal#key", terminal_key_param: "left" }),
    Key.new("↑", "Up", { action: "terminal#key", terminal_key_param: "up" }),
    Key.new("↓", "Down", { action: "terminal#key", terminal_key_param: "down" }),
    Key.new("→", "Right", { action: "terminal#key", terminal_key_param: "right" }),
    Key.new("PgUp", nil, { action: "terminal#key", terminal_key_param: "pgup" }),
    Key.new("PgDn", nil, { action: "terminal#key", terminal_key_param: "pgdn" }),
    Key.new("Paste", nil, { terminal_target: "paste", action: "terminal#paste" }),
    Key.new("⌨", "Toggle keyboard", { action: "terminal#toggleKeyboard" }),
  ]

  def call
    tag.div(class: "key-bar flex flex-none gap-[3px] overflow-x-auto border-t border-base-300 bg-base-200 p-[3px]",
        data: { terminal_target: "keybar", action: "mousedown->terminal#keepFocus" }) do
      safe_join(KEYS.map do |key|
        tag.button(key.label, type: "button", aria: { label: key.aria }, data: key.data,
          class: "btn btn-sm h-[38px] min-w-10 flex-[1_0_auto] px-1.5 text-[13px] font-normal")
      end)
    end
  end
end
