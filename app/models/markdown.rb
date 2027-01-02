# The model's Markdown as HTML, for the chat: CommonMark with GitHub's
# extensions, and code blocks highlighted by Rouge (styled in
# application.css, for light and dark).
#
# The model's own HTML is kept, but sanitized: only the TAGS and ATTRIBUTES
# here, so no forms, iframes, ids or classes, styles cleaned by Loofah,
# and links' schemes checked. Scripts, and ```html embed blocks, run in a
# sandboxed frame of their own, never the page (see Markdown::Embed).
# Images show, and some become players
# (see Markdown::Media). They're fetched from the URL the model wrote, so a
# model led astray by something it read could put what it read in one. So
# only those from trusted hosts load by themselves (TrustedMediaHost), and
# the rest wait for a click. The project's own files, referred to as
# attachment:ID (see Attachments), are overbee's, so they always load.
# Bare URLs read without their scheme, and plain http links are marked
# insecure (see Markdown::Links). Magnet links are kept (see
# Markdown::Magnets).
module Markdown
  OPTIONS = {
    parse: {smart: false},
    # full_info_string keeps what follows a fence's language, as data-meta,
    # which marks ```html embed (Markdown::Embed)
    render: {unsafe: true, escape: false, hardbreaks: false, full_info_string: true},
    extension: {strikethrough: true, tagfilter: false, table: true, autolink: true, tasklist: true, header_ids: nil, footnotes: false}
  }

  TAGS = %w[
    p br hr div span center h1 h2 h3 h4 h5 h6 a strong b em i u s strike del ins mark small big sub sup
    kbd samp var code tt pre blockquote q cite abbr dfn time ul ol li dl dt dd
    table thead tbody tfoot tr th td caption colgroup col
    img video audio source figure figcaption details summary input
  ].to_set
  ATTRIBUTES = %w[
    href src alt title width height align valign colspan rowspan span start reversed datetime lang style
    type checked disabled open controls loop muted playsinline poster data-attachment data-embed data-magnet
  ].to_set
  # Gone with what's in them, rather than leaving their text behind as the
  # sanitizer would
  DROPPED = %w[script style noscript template textarea select head title]

  SANITIZER = Rails::HTML5::SafeListSanitizer.new

  module_function

  # id, a prefix for the ids of the media in it, which keep them in place
  # as the message is morphed, rather than reloading (application.js),
  # trust, whose media loads by itself, the trusted hosts' by default, and
  # attachments, the chat's project's (Attachments), which attachment:ID
  # references show. Without them, those are left as text.
  def to_html(text, id: nil, trust: nil, attachments: nil)
    return "".html_safe if text.blank?
    trust ||= TrustedMediaHost.trust
    html = Commonmarker.to_html(text, options: OPTIONS, plugins: {syntax_highlighter: nil})
    fragment, embeds = sanitize(html)
    fragment.css("pre").each do |pre|
      pre.replace(Nokogiri::HTML5.fragment(highlight(pre.text, pre["lang"])))
    end
    checkboxes(fragment)
    Media.show(fragment, id, trust, attachments)
    Embed.show(fragment, embeds, id, trust)
    Links.show(fragment)
    Magnets.show(fragment)
    fragment.css("a[href]").each do |link|
      next if Magnets.magnet?(link["href"])
      link["target"] = "_blank"
      link["rel"] = "noopener noreferrer"
    end
    fragment.to_html.html_safe
  end

  # The sanitized fragment, and the embeds taken out of it (Markdown::Embed)
  def sanitize(html)
    fragment = Nokogiri::HTML5.fragment(html)
    embeds = Embed.extract(fragment)
    Media.unwrap(fragment)
    Magnets.mark(fragment)
    fragment.css(DROPPED.join(", ")).each(&:remove)
    [Nokogiri::HTML5.fragment(SANITIZER.sanitize(fragment.to_html, tags: TAGS, attributes: ATTRIBUTES)), embeds]
  end

  # A task list's, which is the only input there is
  def checkboxes(fragment)
    fragment.css("input").each do |input|
      next input.remove unless input["type"] == "checkbox"
      input["disabled"] = ""
    end
  end

  # Extensions Rouge doesn't know, and the language to read each as
  LANGUAGES = {".jsonc" => "json", ".json5" => "json"}

  # A file's source, highlighted as its name says, or its #! line, or plain
  def highlight_file(source, name)
    # Some extensions are several languages', such as .h: the first will do
    language = LANGUAGES[File.extname(name).downcase] || Rouge::Lexer.guesses(filename: name, source:).first&.tag
    highlight(source, language)
  end

  # Source as a highlighted <pre>, in language (a name or alias Rouge
  # knows), or plain if there isn't one
  def highlight(source, language = nil)
    lexer = (Rouge::Lexer.find_fancy(language.to_s, source) if language.present?) || Rouge::Lexers::PlainText
    code = Rouge::Formatters::HTML.new.format(lexer.lex(source.to_s))
    %(<pre class="highlight"><code>#{code}</code></pre>).html_safe
  end
end
