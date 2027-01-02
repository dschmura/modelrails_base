require "rails_helper"

# See /docs/developer/security (Cookie classification). Not seen: set_cookie, a Set-Cookie header, += and &&=, a jar or document by another name,
# scripts from vendor/ or other sites, gems without an engine, a consent category held in a variable, and consent read in JavaScript.
RSpec.describe "Every cookie is classified" do
  # Names the source doesn't spell out, by the file that writes them. A file with two such writes has a list of two.
  def names_made_by_code
    {
      "app/controllers/concerns/authenticatable.rb" => Authenticatable.session_cookie,
      "app/javascript/controllers/sidebar_controller.js" => sidebar_cookie,
      "lib/biscuit/consent.rb" => Biscuit.configuration.cookie_name.to_sym
    }
  end

  def sidebar_cookie
    Rails.root.join("app/javascript/controllers/sidebar_controller.js").read[/static COOKIE = "([\w.-]+)"/, 1]&.to_sym
  end

  def how_to_list
    "list it in config/initializers/biscuit.rb with its category:, reason:, words: and lasts:, give it an entry in " \
      "cookie_list.en.yml, and add its row to security.md. Steps: /docs/developer/security (Cookie classification)"
  end

  def classified = Rails.application.config.cookie_classification.keys

  def jar_write = /\b(?:cookies|cookie_jar)(?:\s*\.\s*\w+)*\s*(?<key>\[(?:[^\[\]]|\g<key>)*\])\s*(?:\|\|)?=(?![=~>])/

  def script_write = /\bdocument\.cookie\s*=(?!=)\s*(?<value>["'`]?[^\n]*)/

  def store_write = /\b(?:cookieStore|Cookies)\.set\(\s*(?<args>[^)]*)/

  # The literal name of each cookie the source writes, or nil where code makes the name.
  def names_written_in(source, comment: /^\s*#.*$/)
    code = source.gsub(comment, "")
    jar = code.to_enum(:scan, jar_write).map { $~[:key][/\A\[\s*(?::|["'])([\w.-]+)["']?\s*\]\z/, 1] }
    script = code.to_enum(:scan, script_write).map { $~[:value][/\A["'`]([\w.-]+)=/, 1] }
    store = code.to_enum(:scan, store_write).map { $~[:args][/\A(?:\{[^}]*?\bname:\s*)?(["'`])([\w.-]+)\1/, 2] }
    (jar + script + store).map { it&.to_sym }
  end

  # The consent categories the source asks about. Other objects answer allowed? too, so there only Biscuit's own count.
  def categories_asked_in(source, comment: /^\s*#.*$/)
    code = source.gsub(comment, "")
    helper = code.scan(/\bbiscuit_allowed\?[\s(]\s*[:"'](\w+)/).flatten
    consent = code.scan(/\.\s*allowed\?[\s(]\s*[:"'](\w+)/).flatten & Biscuit.configuration.categories.keys.map(&:to_s)
    (helper + consent).uniq.map(&:to_sym) - [ :necessary ]
  end

  def comment_in(path)
    case File.extname(path)
    when ".js", ".mjs" then %r{^\s*(?://|/?\*).*$}
    when ".erb" then /<%#.*?%>/m
    else /^\s*#.*$/
    end
  end

  def app_files = Dir.glob(Rails.root.join("{app,lib,config}/**/*.{rb,rake,erb,js,mjs}")).select { File.file?(it) }

  def source_files
    engines = Rails::Engine.subclasses.map { it.instance.root }.uniq - [ Rails.root ]
    gems = engines.flat_map { |root| Dir.glob(root.join("{app,lib}/**/*.{rb,rake,erb,js,mjs}")) }
    (app_files + gems.reject { it.include?("/templates/") }).uniq.select { File.file?(it) }
  end

  def writes
    source_files.flat_map do |path|
      names_written_in(File.read(path).scrub, comment: comment_in(path)).map { |name| [ path, name ] }
    end
  end

  it "finds each way of writing one, and its name" do
    found = {
      "cookies[:a] = 1" => :a,
      "cookies['a'] = { value: 1 }" => :a,
      "cookies.signed[:a] = 1" => :a,
      "cookies.encrypted[:a] = 1" => :a,
      "cookies.permanent.signed[\"a-b\"] = 1" => :"a-b",
      "cookies[:a] ||= 1" => :a,
      "request.cookie_jar[:a] = 1" => :a,
      "cookies[config.cookie_name] = {" => nil,
      "cookies[names[:a]] = 1" => nil,
      "cookies[\"a_\#{port}\"] = 1" => nil,
      "cookies\n  .signed[:a] = 1" => :a,
      "cookies.permanent.\n  signed[:a] = 1" => :a,
      "cookieStore.set(\"a\", value)" => :a,
      "cookieStore.set({ value: 1, name: 'a' })" => :a,
      "cookieStore.set(name, value)" => nil,
      "Cookies.set('a', value)" => :a,
      "Cookies.set(`a_${id}`, value)" => nil,
      "document.cookie = `a=${value};path=/`" => :a,
      "document.cookie='a=1'" => :a,
      "document.cookie =\n  \"a=1\"" => :a,
      "document.cookie =\n  `${name}=1`" => nil,
      "document.cookie = value" => nil
    }

    expect(found.keys.index_with { names_written_in(it) }).to eq(found.transform_values { [ it ] })
  end

  it "passes over reading, deleting and comments" do
    sources = [ "cookies[:a] == 1", "cookies[:a].presence", "cookies.delete(:a)", "document.cookie.split(';')", "document.cookie === ''", "  # cookies[:a] = 1" ]

    expect(sources.flat_map { names_written_in(it) }).to be_empty
  end

  it "has every name the source spells out on the list" do
    unlisted = writes.select { |_path, name| name && classified.exclude?(name) }

    expect(unlisted).to be_empty, "Not on the list: #{unlisted.inspect}. For each, #{how_to_list}."
  end

  it "has looked at every name made by code" do
    reviewed = names_made_by_code.transform_values { Array(it).size }
    paths = writes.filter_map { |path, name| path unless name }

    found = paths.map { |path| reviewed.keys.find { path.end_with?("/#{it}") } || path }.tally
    unreviewed = found.select { |file, count| count > reviewed.fetch(file, 0) }.keys
    unused = reviewed.select { |file, count| count > found.fetch(file, 0) }.keys

    expect(unreviewed).to be_empty,
      "Code makes a cookie's name in #{unreviewed.join(", ")}. Add the file and the name to names_made_by_code in this spec; then #{how_to_list}."
    expect(unused).to be_empty,
      "names_made_by_code has more than is written in #{unused.join(", ")}. Take out what no longer matches, or correct the path."
  end

  it "has every name made by code on the list" do
    unlisted = names_made_by_code.select { |_file, names| (Array(names) - classified).any? || names.nil? }

    expect(unlisted).to be_empty, "Not on the list, or no name found: #{unlisted.inspect}. For each, #{how_to_list}."
  end

  it "finds each way of asking for consent, and nothing else" do
    asked = {
      "if biscuit_allowed?(:analytics)" => [ :analytics ],
      "if biscuit_allowed? 'analytics'" => [ :analytics ],
      "biscuit_allowed?(:a_new_category)" => [ :a_new_category ],
      "Biscuit::Consent.new(cookies).allowed?(:analytics)" => [ :analytics ],
      "consent\n  .allowed?(:marketing)" => [ :marketing ],
      "biscuit_allowed?(:necessary) && consent.allowed?(:necessary)" => [],
      "calendar.allowed?(:monday)" => [],
      "  # biscuit_allowed?(:analytics)" => []
    }

    expect(asked.keys.index_with { categories_asked_in(it) }).to eq(asked)
  end

  it "has a cookie in every category the app asks consent for" do
    listed = Rails.application.config.cookie_classification.values.pluck(:category)

    unlisted = app_files.flat_map do |path|
      asked = categories_asked_in(File.read(path).scrub, comment: comment_in(path)) - listed
      asked.map { |category| "#{Pathname(path).relative_path_from(Rails.root)} asks about #{category}" }
    end

    expect(unlisted).to be_empty,
      "No cookie is listed for what these ask: #{unlisted.join("; ")}. " \
      "Without one the banner won't show and the script won't load. For each cookie the script sets, #{how_to_list}."
  end
end
