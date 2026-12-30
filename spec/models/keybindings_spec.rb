require "rails_helper"

RSpec.describe Keybindings do
  it "spells combos one way" do
    expect(Keybindings.normalize("ctrl+t")).to eq("Ctrl+T")
    expect(Keybindings.normalize("Shift+Ctrl+Tab")).to eq("Ctrl+Shift+Tab")
    expect(Keybindings.normalize("Ctrl+Shift+?")).to eq("Ctrl+?")
    expect(Keybindings.normalize("Alt+Shift+H")).to eq("Alt+Shift+H")
    expect(Keybindings.normalize("Ctrl++")).to eq("Ctrl++")
    expect(Keybindings.normalize("F11")).to eq("F11")
    expect(Keybindings.normalize("Ctrl+Ctrl+T")).to be_nil
    expect(Keybindings.normalize("Hyper+T")).to be_nil
    expect(Keybindings.normalize("Ctrl+")).to be_nil
    expect(Keybindings.normalize("Ctrl+Banana")).to be_nil
  end

  it "has different defaults in a browser and in the desktop app" do
    bindings = Keybindings.new({})
    expect(bindings.for("web")).to include("fullscreen" => "Alt+Shift+F", "next_tool" => "Alt+Shift+ArrowRight")
    expect(bindings.for("web")).not_to include("close_tab", "new_tab", "new_window", "project_1", "back", "forward")
    expect(bindings.for("desktop")).to include("fullscreen" => "F11", "close_tab" => "Ctrl+W", "new_tab" => "Ctrl+T",
      "new_window" => "Ctrl+Shift+N",
      "next_tab" => "Ctrl+Tab", "prev_tab" => "Ctrl+Shift+Tab", "project_1" => "Alt+1", "project_9" => "Alt+9",
      "reload" => "F5", "reload_alt" => "Ctrl+R", "back" => "Alt+ArrowLeft", "forward" => "Alt+ArrowRight")
  end

  it "has no default a browser keeps, or two actions on one combo" do
    web = Keybindings.new({}).for("web").values.compact
    expect(web.select { Keybindings.reserved?("web", it) }).to be_empty
    expect(web).to eq(web.uniq)
    desktop = Keybindings.new({}).for("desktop").values.compact
    expect(desktop).to eq(desktop.uniq)
  end

  it "lays my changes over the defaults, and resets them" do
    bindings = Keybindings.new({}).set("desktop", "close_tab", "ctrl+shift+w").set("web", "settings", "")
    expect(bindings.for("desktop")["close_tab"]).to eq("Ctrl+Shift+W")
    expect(bindings.for("web")["settings"]).to be_nil
    expect(bindings.overrides).to eq("web" => {"settings" => ""}, "desktop" => {"close_tab" => "Ctrl+Shift+W"})
    expect(bindings.set("desktop", "close_tab", nil).for("desktop")["close_tab"]).to eq("Ctrl+W")
  end

  it "won't bind what a browser keeps, a combo already in use, or a desktop action in a browser" do
    bindings = Keybindings.new({})
    expect { bindings.set("web", "settings", "Ctrl+W") }.to raise_error(Keybindings::Invalid, /Browsers keep Ctrl\+W/)
    expect { bindings.set("web", "settings", "F11") }.to raise_error(Keybindings::Invalid, /Browsers keep/)
    expect { bindings.set("desktop", "settings", "Ctrl+W") }.to raise_error(Keybindings::Invalid, /already Close tab/)
    expect { bindings.set("web", "close_tab", "Alt+W") }.to raise_error(Keybindings::Invalid, /only in the desktop app/)
    expect { bindings.set("web", "nope", "Alt+W") }.to raise_error(Keybindings::Invalid, /Unknown action/)
    expect { bindings.set("tv", "settings", "Alt+W") }.to raise_error(Keybindings::Invalid, /Unknown platform/)
    expect { bindings.set("web", "settings", "Ctrl+Banana") }.to raise_error(Keybindings::Invalid, /isn't a key/)
  end

  it "ignores stored actions that are gone" do
    expect(Keybindings.new("web" => {"gone" => "Alt+G"}).overrides).to eq("web" => {}, "desktop" => {})
  end
end
