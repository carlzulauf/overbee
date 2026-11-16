# The model's Markdown as HTML, for the chat: CommonMark with GitHub's
# extensions, raw HTML escaped rather than passed through, and code blocks
# highlighted by Rouge (styled in application.css, for light and dark).
#
# Images become links to them. The page would otherwise fetch whatever URL
# the model wrote, and a model led astray by a file it read could put what
# it read in one.
module Markdown
  OPTIONS = {
    parse: { smart: false },
    render: { unsafe: false, escape: true, hardbreaks: false },
    extension: { strikethrough: true, table: true, autolink: true, tasklist: true, header_ids: nil, footnotes: false },
  }

  module_function

  def to_html(text)
    return "".html_safe if text.blank?
    html = Commonmarker.to_html(text, options: OPTIONS, plugins: { syntax_highlighter: nil })
    fragment = Nokogiri::HTML5.fragment(html)
    fragment.css("pre").each do |pre|
      pre.replace(Nokogiri::HTML5.fragment(highlight(pre.text, pre["lang"])))
    end
    fragment.css("img").each do |image|
      image.replace(image_link(fragment, image))
    end
    fragment.css("a[href]").each do |link|
      link["target"] = "_blank"
      link["rel"] = "noopener noreferrer"
    end
    fragment.to_html.html_safe
  end

  def image_link(fragment, image)
    text = image["alt"].presence || image["src"].presence || "image"
    return Nokogiri::XML::Text.new(text, fragment.document) if image["src"].blank?
    Nokogiri::XML::Node.new("a", fragment.document).tap do |link|
      link["href"] = image["src"]
      link.content = text
    end
  end

  # Source as a highlighted <pre>, in language (a name or alias Rouge
  # knows), or plain if there isn't one
  def highlight(source, language = nil)
    lexer = (Rouge::Lexer.find_fancy(language.to_s, source) if language.present?) || Rouge::Lexers::PlainText
    code = Rouge::Formatters::HTML.new.format(lexer.lex(source.to_s))
    %(<pre class="highlight"><code>#{code}</code></pre>).html_safe
  end
end
