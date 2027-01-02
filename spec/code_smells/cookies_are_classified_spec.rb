require "rails_helper"

# A cookie written here or in a gem's engine is on the list people read: /docs/developer/security (Cookie classification).
# Known gaps: set_cookie, a jar under another name, scripts from vendor/ or another site, and gems without an engine.
RSpec.describe "Every cookie is classified" do
  # A name the source doesn't spell out, by the file that writes it. One write a file, so a second one is looked at too.
  def names_made_by_code
    {
      "app/controllers/concerns/authenticatable.rb" => Authenticatable.session_cookie,
      "app/javascript/controllers/sidebar_controller.js" => :sidebar_collapsed,
      "lib/biscuit/consent.rb" => Biscuit.configuration.cookie_name.to_sym
    }
  end

  def classified = Rails.application.config.cookie_classification.keys

  def jar_write = /\b(?:cookies|cookie_jar)(?:\.\w+)*\s*(?<key>\[(?:[^\[\]]|\g<key>)*\])\s*(?:\|\|)?=(?![=~>])/

  def script_write = /\bdocument\.cookie\s*=(?!=)\s*(?<value>["'`]?[^\n]*)/

  # The literal name of each cookie the source writes, or nil where code makes the name.
  def names_written_in(source, comment: /^\s*#.*$/)
    code = source.gsub(comment, "")
    jar = code.to_enum(:scan, jar_write).map { $~[:key][/\A\[\s*(?::|["'])([\w.-]+)["']?\s*\]\z/, 1] }
    script = code.to_enum(:scan, script_write).map { $~[:value][/\A["'`]([\w.-]+)=/, 1] }
    (jar + script).map { it&.to_sym }
  end

  def source_files
    app = Dir.glob(Rails.root.join("{app,lib,config}/**/*.{rb,rake,erb,js,mjs}"))
    engines = Rails::Engine.subclasses.map { it.instance.root }.uniq - [ Rails.root ]
    gems = engines.flat_map { |root| Dir.glob(root.join("{app,lib}/**/*.{rb,rake,erb,js,mjs}")) }
    (app + gems.reject { it.include?("/templates/") }).uniq.select { File.file?(it) }
  end

  def writes
    source_files.flat_map do |path|
      comment = path.end_with?("js") ? %r{^\s*(?://|/?\*).*$} : /^\s*#.*$/
      names_written_in(File.read(path).scrub, comment: comment).map { |name| [ path, name ] }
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

    expect(unlisted).to be_empty, "Add to config/initializers/biscuit.rb and security.md: #{unlisted.inspect}"
  end

  it "has looked at every name made by code, and has it on the list" do
    paths = writes.filter_map { |path, name| path unless name }

    reviewed = paths.map { |path| names_made_by_code.keys.find { path.end_with?("/#{it}") } || path }

    expect(reviewed).to match_array(names_made_by_code.keys)
    expect(names_made_by_code.values - classified).to be_empty
  end
end
