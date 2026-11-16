# The model's Markdown as HTML, for the chat: CommonMark with GitHub's
# extensions, raw HTML escaped rather than passed through, and code blocks
# highlighted by Rouge (styled in application.css, for light and dark).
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
    fragment.css("a[href]").each do |link|
      link["target"] = "_blank"
      link["rel"] = "noopener noreferrer"
    end
    fragment.to_html.html_safe
  end

  # Source as a highlighted <pre>, in language (a name or alias Rouge
  # knows), or plain if there isn't one
  def highlight(source, language = nil)
    lexer = (Rouge::Lexer.find_fancy(language.to_s, source) if language.present?) || Rouge::Lexers::PlainText
    code = Rouge::Formatters::HTML.new.format(lexer.lex(source.to_s))
    %(<pre class="highlight"><code>#{code}</code></pre>).html_safe
  end
end
