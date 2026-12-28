# The web_search tool's providers in Settings (see WebSearch): SearXNG's
# URL and Brave's API key, saved, removed and tried, and which is the
# default, for every chat
class WebSearchSettingsController < ApplicationController
  def default
    WebSearch.default = params[:id].to_s.presence_in(WebSearch::DEFAULTS) || WebSearch.default
    done "#{SearchProvider::NAMES.fetch(WebSearch.default)} is the default."
  end

  # Saves SearXNG's URL, or Brave's key, which Brave's asked about first
  def update
    provider = SearchProvider.find_or_initialize_by(kind: params[:kind])
    provider.assign_attributes((params[:kind] == "brave") ? {api_key: params[:api_key].to_s} : {base_url: params[:base_url].to_s})
    if provider.save
      WebSearch::Searxng.forget_health
      done "#{provider.name} is saved. #{WebSearch.status}"
    else
      done provider.errors.full_messages.to_sentence, alert: true
    end
  end

  def destroy
    provider = SearchProvider.find_by(kind: params[:kind])
    provider&.destroy
    done "#{SearchProvider::NAMES.fetch(params[:kind])} is removed. #{WebSearch.status}"
  end

  # Searches with each provider set up, saying what each found
  def test
    clients = WebSearch.configured
    return done("Nothing to try: add a SearXNG URL or a Brave API key.", alert: true) if clients.empty?
    failed = false
    lines = clients.map do |client|
      results = client.search("overbee", count: 3)
      "#{client.name} found #{results.size} #{"result".pluralize(results.size)}#{" (#{results.first.title})" if results.any?}."
    rescue WebSearch::Error => e
      failed = true
      "#{client.name} failed: #{e.message}."
    end
    done lines.join(" "), alert: failed
  end

  private

  def done(message, alert: false)
    redirect_to settings_path(anchor: "web-search"), (alert ? :alert : :notice) => message, :status => :see_other
  end
end
