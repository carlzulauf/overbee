# The emulator this device uses, kept in a long-term cookie
class EmulatorsController < ApplicationController
  def update
    emulator = Emulator.pick(params[:id])
    cookies.permanent[:overbee_emulator] = { value: emulator.id, same_site: :lax }
    redirect_back fallback_location: root_url, status: :see_other
  end
end
