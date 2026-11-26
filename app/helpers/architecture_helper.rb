# The architecture page's code samples, links out, and the pieces its flow
# charts are drawn from: boxes, arrows, the packets that travel them, and
# the parts each step of a chart lights (see flow_controller.js).
module ArchitectureHelper
  # A part of a chart lit only at its steps, dimmed at the others
  FLOW_PART = "transition-opacity duration-500 opacity-20 data-lit:opacity-100"

  # Each tone's box outline and fill, and its title's color
  TONES = {
    base: ["fill-base-100 stroke-base-content/25", "fill-base-content"],
    muted: ["fill-base-200 stroke-base-content/15", "fill-base-content"],
    primary: ["fill-primary/10 stroke-primary", "fill-base-content"],
    secondary: ["fill-secondary/10 stroke-secondary", "fill-base-content"],
    accent: ["fill-accent/10 stroke-accent", "fill-base-content"],
    info: ["fill-info/10 stroke-info", "fill-base-content"],
    success: ["fill-success/10 stroke-success", "fill-base-content"],
    warning: ["fill-warning/15 stroke-warning", "fill-base-content"],
    error: ["fill-error/10 stroke-error", "fill-base-content"],
  }.freeze

  # Each tone's line and arrowhead (the markers are in architecture/_markers)
  LINES = {
    base: ["stroke-base-content/40", "arch-arrow-base"],
    primary: ["stroke-primary", "arch-arrow-primary"],
    secondary: ["stroke-secondary", "arch-arrow-secondary"],
    accent: ["stroke-accent", "arch-arrow-accent"],
    info: ["stroke-info", "arch-arrow-info"],
    success: ["stroke-success", "arch-arrow-success"],
    warning: ["stroke-warning", "arch-arrow-warning"],
    error: ["stroke-error", "arch-arrow-error"],
  }.freeze

  # The code in the block, as the template has it, highlighted as the chat's
  # is (Markdown.highlight), with its common indentation and surrounding
  # blank lines taken off:
  #
  #   <%= architecture_code("sh") do %>
  #     ssh -o BatchMode=yes frix -- tmux ls
  #   <% end %>
  def architecture_code(language = "ruby", &block)
    Markdown.highlight(capture(&block).to_str.strip_heredoc.strip, language)
  end

  # A link to a library, project, article or standard, in a new tab
  def reference_link(label, url, **options)
    classes = options.delete(:class) || "link link-hover link-primary"
    link_to label, url, target: "_blank", rel: "noopener noreferrer", class: classes, **options
  end

  # The attributes of a part of a chart that's lit at steps ("1 3"), for an
  # SVG element or any other
  def flow_part(steps, classes = nil)
    tag.attributes(data: { flow_target: "part", flow_steps: Array(steps).join(" ") }, class: [FLOW_PART, classes].compact.join(" "))
  end

  # A box with a title and lines under it, centered. mono sets the lines in
  # the monospace font, for commands and paths.
  def svg_box(x, y, width, height, title, lines = [], tone: :base, mono: false, rx: 10)
    box, ink = TONES.fetch(tone)
    center = x + width / 2.0
    top = y + (height - (18 + Array(lines).size * 15)) / 2.0 + 13
    texts = [tag.text(title, x: center, y: top, "text-anchor": "middle", class: "#{ink} text-[13px] font-semibold")]
    Array(lines).each_with_index do |line, index|
      texts << tag.text(line, x: center, y: top + 18 + index * 15, "text-anchor": "middle",
        class: "fill-base-content/70 text-[10.5px]#{" font-mono" if mono}")
    end
    # In a link (<a class="group">), it lights up under the pointer
    hover = "transition-colors group-hover:fill-primary/20 group-hover:stroke-primary"
    safe_join([tag.rect(x:, y:, width:, height:, rx:, class: "#{box} #{hover}", "stroke-width": 1.5), *texts])
  end

  # A line along a path, with an arrowhead at its end, or both ends, and a
  # label at (lx, ly). id names the path, for packets to travel.
  def svg_arrow(d, tone: :base, id: nil, label: nil, lx: nil, ly: nil, both: false, dashed: false, anchor: "middle")
    stroke, marker = LINES.fetch(tone)
    path = tag.path(id:, d:, fill: "none", class: stroke, "stroke-width": 1.75, "marker-end": "url(##{marker})",
      "marker-start": ("url(##{marker})" if both), "stroke-dasharray": ("5 4" if dashed))
    return path unless label
    safe_join([path, tag.text(label, x: lx, y: ly, "text-anchor": anchor, class: "fill-base-content/70 text-[10.5px] font-mono")])
  end

  # A dot travelling a path (svg_arrow's id) over and over, or back along it.
  # Hidden for a device that asks for reduced motion.
  def svg_packet(path_id, duration: 2.4, delay: 0, reverse: false, tone: "fill-primary", radius: 4)
    motion = { dur: "#{duration}s", begin: "#{delay}s", repeatCount: "indefinite", calcMode: "linear" }
    motion.merge!(keyPoints: "1;0", keyTimes: "0;1") if reverse
    tag.circle(r: radius, class: "#{tone} motion-reduce:hidden") do
      tag.animateMotion(**motion) { tag.mpath(href: "##{path_id}") }
    end
  end
end
