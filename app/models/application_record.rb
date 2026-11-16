class ApplicationRecord < ActiveRecord::Base
  primary_abstract_class

  # When it last changed, in microseconds, which a broadcast of it carries
  # as data-version. Action Cable's async adapter can deliver broadcasts out
  # of order, so the page drops one older than what it has (application.js).
  def broadcast_version
    updated_at && (updated_at.to_r * 1_000_000).to_i
  end
end
