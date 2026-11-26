require "rails_helper"
require "socket"

# A real proxy between a socket pair standing in for the browser's hijacked
# connection, and one standing in for the editor's server
RSpec.describe EditorProxy do
  let(:browser) { UNIXSocket.pair }
  let(:server) { UNIXSocket.pair }

  def env(path, **headers)
    Rack::MockRequest.env_for(path, "HTTP_HOST" => "overbee.test", **headers).merge("rack.hijack" => -> { browser.last })
  end

  # The request the server got, up to its blank line
  def request_received
    head = +""
    head << server.last.readpartial(4096) until head.include?("\r\n\r\n")
    head
  end

  after {
    (browser + server).each { |io|
      begin
        io.close
      rescue
        nil
      end
    }
  }

  it "passes a request on as HTTP/1.0, without overbee's cookies, and the response back as it came" do
    described_class.start(env("/editors/local/static/a.js?v=1", "HTTP_COOKIE" => "overbee_session_id=secret; vscode-x=1",
      "HTTP_CONNECTION" => "keep-alive", "HTTP_ACCEPT_ENCODING" => "gzip"), upstream: server.first, path: "/editors/local/static/a.js?v=1")

    head = request_received
    expect(head).to start_with("GET /editors/local/static/a.js?v=1 HTTP/1.0\r\n")
    expect(head).to include("Host: overbee.test\r\n", "Cookie: vscode-x=1\r\n", "Accept-Encoding: gzip\r\n")
    expect(head).not_to include("secret", "Connection")

    server.last.write("HTTP/1.1 200 OK\r\nContent-Type: text/javascript\r\n\r\nalert(1)")
    server.last.close
    expect(browser.first.read).to eq("HTTP/1.1 200 OK\r\nContent-Type: text/javascript\r\n\r\nalert(1)")
  end

  it "adds overbee's options to the workbench's, and its script ahead of the workbench's, fixing up its length" do
    workbench = {"enableWorkspaceTrust" => false, "configurationDefaults" => {"workbench.colorTheme" => "Default Light Modern"},
                 "productConfiguration" => {"linkProtectionTrustedDomains" => ["https://overbee.invalid"]}}
    described_class.start(env("/editors/local/", "HTTP_IF_NONE_MATCH" => "abc", "HTTP_ACCEPT_ENCODING" => "gzip"),
      upstream: server.first, path: "/editors/local/", workbench:, script: "/assets/editor_workbench-1.js")

    head = request_received
    expect(head).not_to include("If-None-Match", "Accept-Encoding")

    settings = CGI.escapeHTML({serverBasePath: "/editors/local", enableWorkspaceTrust: true, configurationDefaults: {"a" => 1},
                               productConfiguration: {"b" => 2}}.to_json)
    page = %(<html><head>\n<meta id="vscode-workbench-web-configuration" data-settings="#{settings}">\n</head><script src="w.js"></script><p>é</p>)
    server.last.write("HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: #{page.bytesize}\r\n\r\n#{page}")
    server.last.close

    response = browser.first.read.force_encoding(Encoding::UTF_8)
    head, body = response.split("\r\n\r\n", 2)
    expect(head.lines.grep(/content-length/i)).to eq(["Content-Length: #{body.bytesize}"])
    configuration = JSON.parse(CGI.unescapeHTML(body[/data-settings="([^"]*)"/, 1]))
    expect(configuration).to eq("serverBasePath" => "/editors/local", "enableWorkspaceTrust" => false,
      "configurationDefaults" => {"a" => 1, "workbench.colorTheme" => "Default Light Modern"},
      "productConfiguration" => {"b" => 2, "linkProtectionTrustedDomains" => ["https://overbee.invalid"]})
    expect(body).to start_with(%(<html><head>\n<script src="/assets/editor_workbench-1.js"></script>\n<meta))
    expect(body).to end_with("<p>é</p>")
  end

  it "keeps a WebSocket's upgrade, and pipes it both ways until one side closes" do
    headers = {"HTTP_CONNECTION" => "Upgrade", "HTTP_UPGRADE" => "websocket", "HTTP_SEC_WEBSOCKET_KEY" => "k", "HTTP_SEC_WEBSOCKET_VERSION" => "13"}
    described_class.start(env("/editors/local/oss-dev", **headers), upstream: server.first, path: "/editors/local/oss-dev")

    head = request_received
    expect(head).to start_with("GET /editors/local/oss-dev HTTP/1.1\r\n")
    expect(head).to include("Connection: Upgrade\r\n", "Upgrade: websocket\r\n", "Sec-Websocket-Key: k\r\n")

    server.last.write("HTTP/1.1 101 Switching Protocols\r\n\r\nfrom server")
    expect(browser.first.readpartial(100)).to eq("HTTP/1.1 101 Switching Protocols\r\n\r\nfrom server")
    browser.first.write("from browser")
    expect(server.last.readpartial(100)).to eq("from browser")

    server.last.close
    expect(browser.first.read).to eq("")
  end
end
