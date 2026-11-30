# A button opening a popover with the form that adds a machine, anchored to the
# button as daisyUI's popover dropdown is. The patterns are Host::NAME and
# Host::SSH, written for the browser, which wants - escaped in a class.
class NewHostFormComponent < ApplicationComponent
  ID = "new-host"
  NAME_PATTERN = '[A-Za-z0-9][A-Za-z0-9_.\-]*'
  SSH_PATTERN = '([A-Za-z0-9_][A-Za-z0-9_.\-]*@)?[A-Za-z0-9_][A-Za-z0-9_.\-]*'
end
