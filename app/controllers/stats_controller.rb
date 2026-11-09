# What's holding resources right now, for checking that nothing leaks
class StatsController < ApplicationController
  def show
    render json: {
      connections: TerminalConnection.count,
      threads: Thread.list.size,
      open_files: Dir.children("/proc/self/fd").size,
      children: child_processes,
      latency: TerminalConnection.latency_report,
    }
  end

  private

  def child_processes
    Dir.glob("/proc/self/task/*/children").sum { |path| File.read(path).split.size }
  end
end
