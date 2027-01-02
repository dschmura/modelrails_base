require "rails_helper"

RSpec.describe PolicyText do
  def operator_contact_is(value)
    allow(Rails.configuration.x.operator).to receive(:contact).and_return(value)
  end

  def text_of(source, **facts) = described_class.new(source, facts: facts.stringify_keys)

  def html_of(source, **facts) = text_of(source, **facts).to_html

  describe "filling in" do
    it "fills in the app's name as text, whatever it holds" do
      html = html_of("<p>Welcome to {app_name}.</p>", app_name: "Salt & <b>Pepper</b>")

      expect(html).to eq("<p>Welcome to Salt &amp; &lt;b&gt;Pepper&lt;/b&gt;.</p>")
    end

    it "uses today's facts unless given others" do
      operator_contact_is("Call the front desk")

      html = described_class.new("<p>{operator_contact}</p>").to_html

      expect(html).to eq("<p>Call the front desk</p>")
    end

    it "fills in every mention, inside other markup too" do
      html = html_of("<p>{app_name} and <strong>{app_name}</strong></p>", app_name: "Salt")

      expect(html).to eq("<p>Salt and <strong>Salt</strong></p>")
    end

    it "fills in once, so a value that holds braces is only text" do
      text = text_of("<p>{app_name}: {other}</p>", app_name: "{other}", other: "{nope}")

      expect(text.to_html).to eq("<p>{other}: {nope}</p>")
      expect(text.unknown_markers).to be_empty
    end

    it "keeps a value as text inside an element whose content is never escaped" do
      html = html_of("<xmp>{app_name}</xmp>", app_name: "</xmp><a href='https://example.org'>x</a>")

      expect(html).to eq("&lt;/xmp&gt;&lt;a href='https://example.org'&gt;x&lt;/a&gt;")
    end
  end

  describe "the operator's contact" do
    it "mails an email address" do
      operator_contact_is("conduct@example.org")

      html = html_of("<p>Write to {operator_contact}.</p>", operator_contact: "conduct@example.org")

      expect(html).to eq('<p>Write to <a href="mailto:conduct@example.org">conduct@example.org</a>.</p>')
    end

    it "stays text when it can't be linked" do
      operator_contact_is("Salt & <b>Pepper</b>")

      html = html_of("<p>{operator_contact}</p>", operator_contact: "Salt & <b>Pepper</b>")

      expect(html).to eq("<p>Salt &amp; &lt;b&gt;Pepper&lt;/b&gt;</p>")
    end

    it "stays text when it isn't the contact set today" do
      operator_contact_is("new@example.org")

      html = html_of("<p>{operator_contact}</p>", operator_contact: "old@example.org")

      expect(html).to eq("<p>old@example.org</p>")
    end

    it "stays text inside a link, so links never nest" do
      operator_contact_is("conduct@example.org")

      html = html_of('<p><a href="/help">Ask <em>{operator_contact}</em></a></p>', operator_contact: "conduct@example.org")

      expect(html).to eq('<p><a href="/help">Ask <em>conduct@example.org</em></a></p>')
    end

    it "is cleaned like any other link" do
      operator_contact_is("conduct@example.org")
      allow(Operator).to receive(:contact_href).and_return("javascript:alert(1)")

      html = html_of("<p>{operator_contact}</p>", operator_contact: "conduct@example.org")

      expect(html).to eq("<p>conduct@example.org</p>")
    end
  end

  describe "a fact with no value" do
    it "leaves out the sentence that mentions it" do
      html = html_of("<p>Tell us.</p><p>Write to {operator_contact}.</p>", operator_contact: nil)

      expect(html).to eq("<p>Tell us.</p>")
    end

    it "counts a blank string as no value" do
      expect(html_of("<p>Tell us.</p><p>Write to {operator_contact}.</p>", operator_contact: " ")).to eq("<p>Tell us.</p>")
    end

    %w[h1 h3 h6 blockquote].each do |tag|
      it "leaves out a whole #{tag}" do
        html = html_of("<#{tag}>Ask <em>{operator_contact}</em> first</#{tag}><p>Kept</p>", operator_contact: nil)

        expect(html).to eq("<p>Kept</p>")
      end
    end

    it "leaves out only the closest block" do
      source = "<blockquote><p>Kept</p><p>{operator_contact}</p></blockquote><ul><li>Kept</li><li>{operator_contact}</li></ul>"

      html = html_of(source, operator_contact: nil)

      expect(html).to eq("<blockquote><p>Kept</p></blockquote><ul><li>Kept</li></ul>")
    end

    %w[ul ol].each do |tag|
      it "leaves out an #{tag} left empty" do
        html = html_of("<p>Kept</p><#{tag}>\n<li>{operator_contact}</li>\n<li>{operator_contact}</li>\n</#{tag}>", operator_contact: nil)

        expect(html).to eq("<p>Kept</p>")
      end
    end

    it "leaves out what held only an emptied list" do
      html = html_of("<ul><li>Kept</li><li><ul><li><p>{operator_contact}</p></li></ul></li></ul>", operator_contact: nil)

      expect(html).to eq("<ul><li>Kept</li></ul>")
    end

    it "leaves out just the words when no block holds them" do
      expect(html_of("Ask {operator_contact}<p>Kept</p>", operator_contact: nil)).to eq("<p>Kept</p>")
    end

    it "copes with a block that mentions it twice and names the app" do
      html = html_of("<p>{operator_contact}, <em>{operator_contact}</em>, {app_name}</p><p>{app_name}</p>", operator_contact: nil, app_name: "Salt")

      expect(html).to eq("<p>Salt</p>")
    end
  end

  describe "#facts_used" do
    it "holds only the facts mentioned" do
      text = text_of("<p>{app_name}</p>", app_name: "Salt", operator_contact: "conduct@example.org")

      expect(text.facts_used).to eq("app_name" => "Salt")
    end

    it "holds a fact with no value, though its block was left out" do
      text = text_of("<p>{operator_contact} at {app_name}</p>", app_name: "Salt", operator_contact: nil)

      expect(text.facts_used).to eq("app_name" => "Salt", "operator_contact" => nil)
    end

    it "ignores a name that is never filled in" do
      text = text_of('<p>{app_<strong>name</strong>} <a href="/{app_name}">x</a></p><style>{app_name}</style>', app_name: "Salt")

      expect(text.facts_used).to be_empty
    end
  end

  describe "#unknown_markers" do
    it "names a marker it doesn't know" do
      expect(text_of("<p>{app_nmae}</p>").unknown_markers).to eq([ "{app_nmae}" ])
    end

    it "names each one once, as written, and leaves it in the text" do
      text = text_of("<p>{App name} {app_name} {App name}</p><p>{app_nmae}</p>", app_name: "Salt")

      expect(text.unknown_markers).to eq([ "{App name}", "{app_nmae}" ])
      expect(text.to_html).to eq("<p>{App name} Salt {App name}</p><p>{app_nmae}</p>")
    end

    it "doesn't name a fact that has no value" do
      expect(text_of("<p>{operator_contact}</p>", operator_contact: nil).unknown_markers).to be_empty
    end

    %w[strong b].each do |tag|
      it "names a marker split by #{tag} as a person sees it, and doesn't fill it in" do
        text = text_of("<p>{app_<#{tag}>name</#{tag}>}</p>", app_name: "Salt")

        expect(text.unknown_markers).to eq([ "{app_name}" ])
        expect(text.to_html).not_to include("Salt")
      end
    end

    it "names a marker broken over two lines as a person sees it" do
      expect(text_of("<p>{App\n  name}</p>").unknown_markers).to eq([ "{App name}" ])
    end

    it "doesn't pair up braces on either side of a fact" do
      text = text_of("<p>{a {app_name} b}</p>", app_name: "Salt")

      expect(text.unknown_markers).to be_empty
      expect(text.to_html).to eq("<p>{a Salt b}</p>")
    end

    it "doesn't join braces from two paragraphs" do
      expect(text_of("<p>{app_</p><p>name}</p>").unknown_markers).to be_empty
    end

    it "names a marker in a link's address, known or not, and doesn't fill it in" do
      text = text_of('<p><a href="https://example.org/{app_name}">x</a> <a href="{nope}">y</a></p>', app_name: "Salt")

      expect(text.unknown_markers).to eq([ "{app_name}", "{nope}" ])
      expect(text.to_html).to eq('<p><a href="https://example.org/{app_name}">x</a> y</p>')
    end

    it "names a marker in an address the editor has encoded" do
      text = text_of('<p><a href="https://example.org/%7Bapp_name%7d">x</a></p>', app_name: "Salt")

      expect(text.unknown_markers).to eq([ "{app_name}" ])
    end

    it "ignores braces in what is removed" do
      text = text_of("<style>p {color: red}</style><script>{a}</script><svg><text>{b}</text></svg><p title='{c}'>x</p>")

      expect(text.unknown_markers).to be_empty
    end
  end

  describe "cleaning" do
    it "keeps the tags a policy may use" do
      source = '<h3>A</h3><p>b<br><strong>c</strong><em>d</em><a href="/e">e</a></p><ul><li>f</li></ul><ol><li>g</li></ol><blockquote>h</blockquote>'

      expect(html_of(source)).to eq(source)
    end

    it "removes a script or a style with its contents" do
      html = html_of("<p>a<script>alert(1)</script><style>p { color: red }</style>b</p>")

      expect(html).to eq("<p>ab</p>")
    end

    it "removes attributes" do
      html = html_of('<p style="color: red" class="x" onclick="alert(1)" id="y" data-controller="z">a <a href="/b" target="_blank" onfocus="alert(1)">b</a></p>')

      expect(html).to eq('<p>a <a href="/b">b</a></p>')
    end

    it "removes images, drawings and comments" do
      html = html_of('<p>a<img src="x" onerror="alert(1)"><svg><a href="/x">x</a></svg><math><mi>y</mi></math><!-- z -->b</p>')

      expect(html).to eq("<p>ab</p>")
    end

    it "keeps the words of any other tag" do
      expect(html_of('<div>a <span>b</span></div><iframe src="https://example.org">c</iframe>')).to eq("a bc")
    end

    it "turns every other heading into an h3" do
      headings = (1..6).map { |level| "<h#{level}>#{level}</h#{level}>" }.join

      expect(html_of(headings)).to eq((1..6).map { |level| "<h3>#{level}</h3>" }.join)
    end

    [ "http://example.org/a", "https://example.org/a?b=c#d", "HTTPS://example.org", "mailto:a@example.org",
      "tel:+15550100", "/", "/privacy?a=b#c" ].each do |href|
      it "keeps a link to #{href}" do
        expect(html_of(%(<p><a href="#{href}">a</a></p>))).to eq(%(<p><a href="#{href}">a</a></p>))
      end
    end

    [ "javascript:alert(1)", "JaVaScRiPt:alert(1)", "data:text/html,x", "data:image/png,x", "ftp://example.org", "vbscript:x",
      "java\tscript:alert(1)", "java\nscript:alert(1)", " javascript:alert(1)", "\u0001javascript:alert(1)",
      "java&#115;cript:alert(1)", "javascript&colon;alert(1)", "java&Tab;script:alert(1)",
      "//example.org", "/\\example.org", "\\\\example.org", "\\/example.org", "/\t/example.org", "/\n\\example.org",
      "&#47;&#47;example.org", "/&sol;example.org", "/&Tab;/example.org", "https://exam\tple.org",
      "page", "#part", "?a=b", "" ].each do |href|
      it "removes a link to #{href.inspect} and keeps its words" do
        expect(html_of(%(<p>a <a href="#{href}">b <em>c</em></a></p>))).to eq("<p>a b <em>c</em></p>")
      end
    end

    it "changes nothing when its own result is cleaned again" do
      html = html_of('<h1>a</h1><div><p>b &amp;lt;script&amp;gt; <a href="/c d">&lt;c&gt;</a></p></div>')

      expect(html_of(html)).to eq(html)
    end
  end

  describe "text nested inside itself" do
    def nested(levels, tag = "i") = "#{"<#{tag}>" * levels}Deep#{"</#{tag}>" * levels}"

    it "is read up to 30 levels deep" do
      expect(html_of(nested(30, "em"))).to eq(nested(30, "em"))
    end

    it "is refused any deeper, before the slow cleaning" do
      allow(described_class::Scrubber).to receive(:new).and_call_original

      %i[to_html blank? unknown_markers facts_used].each do |question|
        expect { text_of("<p>First</p>#{nested(31)}").public_send(question) }.to raise_error(ArgumentError, /30 levels/)
      end

      expect(described_class::Scrubber).not_to have_received(:new)
    end

    it "is refused inside what would be removed anyway" do
      expect { html_of("<svg>#{nested(30, "g")}</svg>") }.to raise_error(ArgumentError)
    end

    it "is far from the limit in a list five levels deep, as word processors paste it" do
      source = "<b>#{"<ul><li><p><span>One</span></p>" * 5}#{"</li></ul>" * 5}</b>"

      html = html_of(source)

      expect(html.scan("<ul>").size).to eq(5)
      expect(html).to include("<p>One</p>")
    end
  end

  describe "#to_text" do
    it "is the words alone, filled in, with a space between blocks and lines" do
      source = "<p>Ask <b>{app_name}</b>,<br>always.</p>\n<ul><li>One &lt;b&gt;</li><li> Two </li></ul><script>x()</script>"

      expect(text_of(source, app_name: "Salt").to_text).to eq("Ask Salt, always. One <b> Two")
    end

    it "leaves out a block about something that is missing" do
      expect(text_of("<p>One.</p><p>Write to {operator_contact}.</p>", operator_contact: nil).to_text).to eq("One.")
    end
  end

  describe "#blank?" do
    [ nil, "", " \n ", "<p><br></p>", "<p>&nbsp;</p>", "<p>\u200B\u200D\u2060\uFEFF</p>", "<ul><li></li></ul>",
      "<script>alert(1)</script>", '<p><img src="x"></p>' ].each do |source|
      it "is true for #{source.inspect}" do
        expect(text_of(source).blank?).to be(true)
      end
    end

    it "is true when everything was left out" do
      expect(text_of("<p>{operator_contact}</p>", operator_contact: nil).blank?).to be(true)
    end

    it "is false when a word is left" do
      expect(text_of("<p>&nbsp;a</p>").blank?).to be(false)
    end
  end

  it "takes every section as the template words it", :template_only do
    operator_contact_is("conduct@example.org")
    document = PolicyDocument.find("code_of_conduct", paths: [ Rails.root.join("config/policies.yml") ])
    sources = document.sections.map(&:source)

    texts = sources.map { |source| text_of(source, app_name: "Salt", operator_contact: "conduct@example.org") }

    expect(texts.flat_map(&:unknown_markers)).to be_empty
    expect(texts.map(&:blank?)).to all(be(false))
    expect(texts.map(&:to_html).join).to include('<a href="mailto:conduct@example.org">conduct@example.org</a>')
  end
end
