# The /architecture page's diagrams, drawn as inline SVG, and its code
# samples. Anything with data-steps is lit by architecture_stepper_controller.js
# while its stepper is on one of those steps (counting from 1), and anything
# with data-from is shown from that step on.
module ArchitectureHelper
  # A box in a diagram: a title, and a line or two under it. With href, it's
  # a link, to the chapter that goes into it.
  def arch_node(x:, y:, w:, title:, sub: nil, h: nil, steps: nil, href: nil, kind: nil, from: nil)
    lines = Array(sub)
    h ||= lines.empty? ? 40 : 34 + lines.size * 16
    middle = x + w / 2.0
    # A frame's title goes at its top, above what's inside it
    title_y = (lines.empty? && kind != "frame") ? y + h / 2.0 + 5 : y + 22
    texts = [tag.text(title, x: middle, y: title_y, class: "arch-node-title", "text-anchor": "middle")]
    lines.each_with_index do |line, index|
      texts << tag.text(line, x: middle, y: y + 40 + index * 16, class: "arch-node-sub", "text-anchor": "middle")
    end
    node = tag.g(class: ["arch-node", kind && "arch-node-#{kind}", href && "arch-node-link"], data: arch_step_data(steps, from)) do
      safe_join([tag.rect(x:, y:, width: w, height: h, rx: 10), *texts])
    end
    href ? tag.a(node, href:, "aria-label": title) : node
  end

  # A line between boxes, from an SVG path, with an optional label
  def arch_edge(d, steps: nil, from: nil, label: nil, at: nil, flow: false, kind: nil, anchor: "middle", arrow: true)
    path = tag.path(d:, class: ["arch-edge", flow && "arch-edge-flow", *Array(kind).map { "arch-edge-#{it}" }], "marker-end": ("url(#arch-arrow)" if arrow))
    text = tag.text(label, x: at[0], y: at[1], class: "arch-label", "text-anchor": anchor) if label && at
    tag.g(safe_join([path, text].compact), data: arch_step_data(steps, from))
  end

  # A dot travelling a path: forever, or each time its step comes round
  def arch_packet(d, dur: 2, delay: 0, steps: nil, kind: nil, r: 5)
    timing = steps ? { begin: "indefinite", fill: "freeze" } : { begin: "-#{delay}s", repeatCount: "indefinite" }
    motion = tag.animateMotion(path: d, dur: "#{dur}s", calcMode: "linear", **timing)
    tag.circle(motion, r:, class: ["arch-packet", kind && "arch-packet-#{kind}"], data: arch_step_data(steps, nil))
  end

  # The arrowhead every edge ends in, once for the page, in an SVG of its own
  # that's never hidden, as a marker in a hidden one doesn't draw
  def arch_defs
    tag.defs do
      tag.marker(id: "arch-arrow", viewBox: "0 0 10 10", refX: 9, refY: 5, markerWidth: 7, markerHeight: 7, orient: "auto-start-reverse") do
        tag.path(d: "M 0 0 L 10 5 L 0 10 z", class: "arch-arrowhead")
      end
    end
  end

  # Code, highlighted as the chat highlights it, from the block's text, with
  # its indentation taken off
  def arch_code(language = "ruby", &block)
    Markdown.highlight(capture(&block).to_str.strip_heredoc.strip, language)
  end

  # A link out, to a library, project, article or standard
  def arch_link(text, url)
    link_to text, url, target: "_blank", rel: "noopener noreferrer", class: "arch-link"
  end

  # The emulators there are, linked, as "a, b and c": from their own
  # emulator.yml, as nothing outside emulators/ may name one
  def arch_emulators(about: false)
    links = Emulator.all.map do |emulator|
      link = emulator.url ? arch_link(emulator.label, emulator.url) : emulator.label
      about && emulator.about ? safe_join([link, " (#{emulator.about})"]) : link
    end
    to_sentence(links)
  end

  # A file in this repository, as code
  def arch_file(path)
    tag.code(path, class: "arch-file")
  end

  private

  def arch_step_data(steps, from)
    { steps: steps && Array(steps).join(" "), from: }.compact
  end
end
