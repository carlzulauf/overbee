# rbbot-doc: `Open3` is there, loaded on first use, so don't require it:
#   `out, status = Open3.capture2e("git", "status")`, or `capture3` for stdout
#   and stderr apart.
autoload :Open3, "open3"
