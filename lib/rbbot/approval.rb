module Rbbot
  # My decision on a script or an edit, before it runs.
  #
  # Whatever asks for it is an approver: a callable taking (kind, payload,
  # context) and returning an Approval. kind is :script, :edit, :transfer,
  # :wait, :share or :connector.
  # A script's payload has :source (as it will run) and :original (as the
  # model wrote it), which are the same now that nothing is autocorrected; an
  # edit's has :path and :diff; and a transfer's, a file copied onto or off
  # the host (see Context#transfer), has :summary, a sentence saying what's
  # copied where, and :source, the Ruby that does it on the host; and a
  # wait's (see Rbbot::Tools::Wait), :summary, how long and how often, and
  # :source, its condition, run on the host till it's true; and a share's,
  # an attachment shared publicly (see Rbbot::Tools::ShareAttachment),
  # :summary, what's shared at what link; and a
  # connector's call (see Rbbot::ConnectorTool), :connector, :tool and
  # :arguments, which is asked even on auto-run.
  #
  # An approver may block until I decide. A reply runs in an Active Job
  # thread, not a request, so it can wait on the GUI: the approver records
  # what's waiting, broadcasts it, and polls the record until Run or Reject
  # sets it (Approval.poll), or until the chat is stopped. RubyLLM instead
  # pauses the call and runs it again once answered, which Rbbot::RubyLlmTool
  # wires up, so nothing waits in a thread at all.
  Approval = Data.define(:approved, :reason) do
    def self.approve = new(approved: true, reason: nil)
    def self.reject(reason = nil) = new(approved: false, reason: reason.presence)

    # Calls check every interval until it returns an Approval, or the context
    # is stopped, which rejects
    def self.poll(context, interval: 0.5)
      loop do
        return reject("Stopped") if context.stopped?
        decision = yield
        return decision if decision
        sleep interval
      end
    end

    def approved? = approved
  end

  # Approves everything, as a chat on auto-run does
  Approval::AUTO = ->(_kind, _payload, _context) { Approval.approve }
end
