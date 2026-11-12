# Stands in for a host's sessions while its frame loads
class HostSkeletonComponent < ViewComponent::Base
  def initialize(host:)
    @host = host
  end
end
