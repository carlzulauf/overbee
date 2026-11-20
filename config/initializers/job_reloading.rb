# A job holds the load interlock for as long as it runs, and a chat's reply
# runs for minutes, or hours while a call waits on my approval. A reload
# asked for meanwhile waits for every running job, and every request after
# it waits behind the reload, so the app hangs until the reply's done, or
# for good if the reply waits on an approval that's a request itself. So in
# development, code that changed while a job ran is reloaded once none is
# running, and until then requests get the code they had.
#
# Here rather than in app/ or lib/, so it isn't reloaded itself.
module RunningJobs
  @count = 0
  @lock = Mutex.new

  class << self
    def during
      @lock.synchronize { @count += 1 }
      yield
    ensure
      @lock.synchronize { @count -= 1 }
    end

    def any? = @lock.synchronize { @count.positive? }
  end

  # For the app's reloader: no reload while a job runs. Rails keeps a change
  # it's seen until it's reloaded, so one put off isn't lost.
  module DeferReload
    def check! = !RunningJobs.any? && super
  end
end

if Rails.application.config.enable_reloading
  # Every job's run, counted outside Active Job's own reloader.wrap, which is
  # registered before this and prepended too, so a job is counted for as
  # long as it holds the interlock. The callback isn't told which job it
  # runs, but a short one only puts a reload off for as long as it takes.
  ActiveSupport.on_load(:active_job) do
    ActiveJob::Callbacks.singleton_class.set_callback(:execute, :around, prepend: true) do |_, inner|
      RunningJobs.during { inner.call }
    end
  end

  Rails.application.reloader.singleton_class.prepend(RunningJobs::DeferReload)
end
