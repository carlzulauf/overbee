# The groups timed inside the app, run by bench:requests and bench:rbbot as
#
#     bin/rails runner lib/tasks/bench/app.rb <group>
#
# in the environment being timed, against the suite's database, which this
# seeds: this machine, a project in the checkout, and a long chat. Results go
# to BENCH_OUT as JSON.
#
# Requests go straight to the app, as Puma would hand them over, from
# loopback. They're real: the dashboard asks this machine's tmux and tproj,
# as it would for me.
require_relative "suite"

module Bench
  module App
    PROJECT = "overbee-bench"
    CHAT = "Benchmark chat"
    EXCHANGES = 100

    module_function

    def requests
      host, project, chat = seed
      group = "requests, #{Rails.env}"
      pages = {
        "/up" => "/up",
        "dashboard" => "/",
        "host page" => "/hosts/#{host.name}",
        "project page" => "/hosts/#{host.name}/projects/#{project.key}",
        "chat, #{chat.messages.count} messages" => "/hosts/#{host.name}/projects/#{project.key}/chats/#{chat.id}",
        "desktop tab strip" => "/desktop/tabs",
        "stylesheet, from Propshaft" => ActionController::Base.helpers.asset_path("tailwind.css"),
      }
      pages.map do |name, path|
        Bench.measure(group, name, runs: Bench.runs(20), warmup: 3) { get(path) }
      end
    end

    def rbbot
      host, = seed
      group = "rbbot, #{Rails.env}"
      reply = long_reply
      [
        Bench.measure(group, "markdown, a #{reply.lines.size}-line reply", runs: Bench.runs(20), warmup: 2) do
          Markdown.to_html(reply)
        end,
        # development requires standard here; native did when it booted
        Bench.measure(group, "lint, the process's first", runs: 1) { lint },
        Bench.measure(group, "lint, its config built again", runs: Bench.runs(5),
          before: -> { Rbbot::Lint.instance_variable_set(:@config_store, nil) }) { lint },
        Bench.measure(group, "lint, warm", runs: Bench.runs(20), warmup: 2) { lint },
        Bench.measure(group, "script round trip, this machine's ruby", runs: Bench.runs(10), warmup: 1) do
          result = Rbbot::Runner.new(host, Dir.tmpdir).run("puts 1")
          raise "the script failed: #{result.stderr.presence || result.status}" unless result.success?
        end,
        # The checkout, whose flake's dev shell the script runs in
        Bench.measure(group, "script round trip, the project's flake", runs: Bench.runs(10), warmup: 1) do
          result = Rbbot::Runner.new(host, Rails.root.to_s).run("puts 1")
          raise "the script failed: #{result.stderr.presence || result.status}" unless result.success?
        end,
      ]
    end

    def seed
      host = Host.find_or_create_by!(name: Socket.gethostname)
      project = host.projects.find_or_create_by!(key: PROJECT) { it.directory = Rails.root.to_s }
      chat = project.chats.find_by(title: CHAT) || seed_chat(project)
      [host, project, chat]
    end

    # Questions, and replies of a few screens each, every fifth reading a file
    def seed_chat(project)
      chat = project.chats.create!(title: CHAT)
      reply = long_reply(sections: 3)
      EXCHANGES.times do |i|
        chat.messages.create!(role: "user", content: "Question #{i + 1}: what does `Host#run` do with step #{i + 1}?")
        message = chat.messages.create!(role: "assistant", content: reply, llm_model_name: "bench-model",
          input_tokens: 4000 + i, output_tokens: 600, tokens_per_second: 42.0)
        next unless (i % 5).zero?
        message.tool_calls.create!(call_id: "read-#{i}", name: "read_file", arguments: { "path" => "app/models/host.rb" },
          status: "done", result: Rails.root.join("app/models/host.rb").read)
      end
      chat.update!(last_message_at: Time.current)
      chat
    end

    def get(path)
      authority = URI(OVERBEE[:urls].first).then { "#{it.host}:#{it.port}" }
      env = Rack::MockRequest.env_for("http://#{authority}#{path}", "REMOTE_ADDR" => "127.0.0.1", "HTTP_HOST" => authority)
      status, headers, body = Rails.application.call(env)
      body.each { }
      body.close if body.respond_to?(:close)
      return if status == 200
      raise "GET #{path} answered #{status}#{" for #{headers["location"]}" if headers["location"]}"
    end

    def lint
      Rbbot::Lint.check(SCRIPT)
    end

    # A model's reply as they come: prose, lists, tables and code
    def long_reply(sections: 30)
      Array.new(sections) do |i|
        <<~MARKDOWN
          ## Step #{i + 1}: the **#{%w(host project chat terminal editor).fetch(i % 5)}**

          This step reads `app/models/host.rb` and changes how `Host#run` passes its
          environment, so a child gets the system's `PATH` and [nothing more](https://example.com/#{i}).
          It keeps *every* call an argv array, never a shell string.

          - the first change, to `child_env`
          - the second, to `child_path`, which ~~strips~~ drops the store's entries
          - [x] the specs, which pass

          | Case | Before | After |
          |------|--------|-------|
          | local | #{i}ms | #{i + 1}ms |
          | remote | #{i * 2}ms | #{i * 2 + 1}ms |

          ```ruby
          def self.child_env
            ENV.to_h.slice(*INHERITED_ENV).merge(
              "PATH" => child_path,
              "SHELL" => Etc.getpwuid.shell,
            ).tap { |env| env["LANG"] ||= "C.UTF-8" }
          end

          hosts = Host.enabled.order(:name).map { |host| [host.name, host.local?] }
          puts hosts.to_h.inspect
          ```
        MARKDOWN
      end.join("\n")
    end

    # A script as models write them, with things standard autocorrects
    SCRIPT = <<~'RUBY'
      require 'json'
      require "open3"

      def git(*args)
        output, status = Open3.capture2e('git', *args)
        output.rstrip if status.success?
      end

      files = Dir.glob("app/models/*.rb").map { |path| {path: path, lines: File.readlines(path).size} }
      files = files.sort_by { |file| -file[:lines] }
      largest = files.first(5)
      largest.each do |file|
        puts "#{file[:path]}: #{file[:lines]} lines"
      end
      branch = git("rev-parse", "--abbrev-ref", "HEAD")
      if branch != nil
        puts "on #{branch}"
      end
      summary = {count: files.size, total: files.sum { |f| f[:lines] }, branch: branch}
      puts JSON.pretty_generate(summary)
    RUBY
  end
end

Bench.write_results(ENV.fetch("BENCH_OUT"), Bench::App.public_send(ARGV.fetch(0)))
