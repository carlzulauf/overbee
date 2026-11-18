# rbbot-gem: faraday ~> 2.15
# rbbot-doc: `Faraday` is there for HTTP requests, loaded on first use, so
#   don't require it or shell out to curl: `Faraday.get(url, params,
#   headers).body`, `Faraday.post(url, body.to_json, "Content-Type" =>
#   "application/json")`, or a connection, `Faraday.new(url:, headers:) {
#   it.response :raise_error }`, for several requests to one site. A response
#   has `status`, `headers`, `body` and `success?`.
autoload :Faraday, "faraday"
