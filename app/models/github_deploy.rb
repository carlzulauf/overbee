require "open3"

# A deploy of main, started by the Deploy button (DeploysController) once
# GitHub's webhook has said main's moved (DeployStatus). It runs
# bin/deploy_latest as bin/deploy does, as a transient user unit,
# overbee-deploy-<time>-<sha>, outside this overbee's service, so the
# restart it ends with doesn't stop it. Nothing waits for it here:
# `journalctl --user -u overbee-deploy-*` on this machine has its output.
#
# Only production deploys itself (overbee.yml's github_deploys), and only
# it takes GitHub's webhook, signed with the secret the credentials have as
# github_webhook_secret.
#
#   GithubDeploy.new(sha: "a692595...").start!  # => "overbee-deploy-20261211-101500-a692595"
class GithubDeploy
  class Error < StandardError; end

  BRANCH = "refs/heads/main"

  # Whether this overbee deploys itself
  def self.deployable? = OVERBEE[:github_deploys].present?

  # Whether it takes GitHub's webhook
  def self.enabled? = deployable? && secret.present?

  def self.secret = Rails.application.credentials.github_webhook_secret

  # Whether GitHub signed the body, as its X-Hub-Signature-256 says, with the secret
  def self.signed?(body, signature, secret: self.secret)
    return false if secret.blank? || signature.blank?
    expected = "sha256=#{OpenSSL::HMAC.hexdigest("SHA256", secret, body)}"
    ActiveSupport::SecurityUtils.secure_compare(expected, signature)
  end

  # Whether a push event's payload moved main, rather than deleting it
  def self.main_moved?(payload)
    payload["ref"] == BRANCH && !payload["deleted"]
  end

  attr_reader :sha

  def initialize(sha:)
    @sha = sha.to_s
  end

  def unit
    @unit ||= ["overbee-deploy", Time.current.strftime("%Y%m%d-%H%M%S"), sha[/\A\h{7}/]].compact.join("-")
  end

  # Starts it, and returns its unit's name
  def start!
    output, status = Open3.capture2e(*command)
    raise Error, "systemd-run couldn't start #{unit}: #{output.strip}" unless status.success?
    unit
  end

  def command
    ["systemd-run", "--user", "--unit", unit, "--collect", "--quiet",
      "--working-directory=#{Rails.root}", "--setenv=PATH=#{ENV["PATH"]}", "--setenv=LANG=#{ENV.fetch("LANG", "en_US.UTF-8")}",
      "bin/deploy_latest"]
  end
end
