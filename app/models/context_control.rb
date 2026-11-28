# What the settings page's Context section lists: the skills, extensions and
# tools rbbot's chats can be given, each with whether it's on (see
# ContextToggle), and the directories skills and extensions load from.
#
# A chat's skills come from its host, so there's no one list of them. This
# lists the built-in skills and this machine's ~/.agents/skills, along with
# those recent chats found on their hosts, in the user's and the project's
# directories, each skill once by name, with everywhere it was found.
class ContextControl
  Item = Data.define(:name, :description, :sources, :enabled) do
    def enabled? = enabled
  end

  # How many recent chats' environments are looked through for skills
  RECENT_CHATS = 100

  def skill_directories
    [relative(Rbbot::SkillCatalog::BUILT_IN), "~/.agents/skills", "<project>/.agents/skills"]
  end

  def extension_directories = [relative(Rbbot::Extensions.directory)]

  def skills
    disabled = ContextToggle.disabled(:skill)
    found = Hash.new { |hash, name| hash[name] = {description: nil, sources: []} }
    catalogs.each do |catalog|
      catalog.skills.each do |skill|
        found[skill.name][:description] ||= skill.description
        found[skill.name][:sources] |= [relative(skill.dir)]
      end
    end
    found.sort.map do |name, skill|
      Item.new(name:, description: skill[:description], sources: skill[:sources], enabled: !disabled.include?(name))
    end
  end

  def extensions
    disabled = ContextToggle.disabled(:extension)
    Rbbot::Extensions.all.map do |extension|
      Item.new(name: extension.name, description: extension.docs.join(" ").presence,
        sources: [relative(extension.path)], enabled: !disabled.include?(extension.name))
    end
  end

  def tools
    disabled = ContextToggle.disabled(:tool)
    Rbbot::Tools.all.map do |tool|
      Item.new(name: tool.name, description: tool.class.description.to_s.lines.first&.strip,
        sources: [], enabled: !disabled.include?(tool.name))
    end
  end

  private

  # This machine's skills, then each recent chat's host's
  def catalogs
    local = Rbbot::SkillCatalog.new({"user" => Rbbot::SkillCatalog.list(File.join(Dir.home, ".agents", "skills"))})
    recent = Chat.where.not(environment: nil).order(updated_at: :desc).limit(RECENT_CHATS).pluck(:environment)
    [local, *recent.filter_map { |environment| Rbbot::SkillCatalog.new(environment["skills"], built_in: Pathname("/nonexistent")) if environment.is_a?(Hash) }]
  end

  def relative(path)
    path = path.to_s
    home = Dir.home
    if path.start_with?("#{Rails.root}/")
      Pathname(path).relative_path_from(Rails.root).to_s
    elsif path.start_with?("#{home}/")
      "~/#{path.delete_prefix("#{home}/")}"
    else
      path
    end
  end
end
