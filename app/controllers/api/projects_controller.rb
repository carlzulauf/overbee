module Api
  # The project a new session in a directory would go to, found without
  # saving anything
  class ProjectsController < BaseController
    def show
      project = find_project
      render json: { project: { key: project.key, directory: project.directory, machine: project.host.name, saved: project.persisted? } }
    end
  end
end
