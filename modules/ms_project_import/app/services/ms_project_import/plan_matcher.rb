module MsProjectImport
  # Tells which plan of a project an uploaded file belongs to. A plan is known by the file name it was first imported
  # under (MsProjectImport::TaskLink#source_filename). The same file name is the same plan. Another file name is a new
  # version of a plan the project already has when most of its tasks are that plan's tasks: the same MS Project task
  # id with the same name. Anything else is a plan of its own, as before.
  class PlanMatcher
    MIN_SHARE = 0.6
    MIN_TASKS = 3

    # `before_import_id`: only the imports made before this one count (the upload being decided is already recorded)
    def initialize(project:, tasks:, filename:, before_import_id: nil)
      @project = project
      @tasks = tasks
      @filename = filename
      @before_import_id = before_import_id
    end

    def call
      return @filename if known?(@filename)

      best = plan_keys.filter_map { |key| [key, share(key)] if matches?(key) }.max_by { |_, share| share }
      best ? best.first : @filename
    end

    private

    attr_reader :project, :tasks

    def known?(key)
      TaskLink.exists?(project_id: project.id, source_filename: key) ||
        earlier_imports.exists?(["COALESCE(plan_key, original_filename) = ?", key])
    end

    def earlier_imports
      imports = Import.where(project_id: project.id)
      @before_import_id ? imports.where("id < ?", @before_import_id) : imports
    end

    def plan_keys
      TaskLink.where(project_id: project.id).distinct.pluck(:source_filename)
    end

    # { task id => name } of the work packages the plan made
    def linked_names(key)
      TaskLink.where(project_id: project.id, source_filename: key).joins(:work_package)
              .pluck(:unique_id, "work_packages.subject").to_h { |uid, subject| [uid, normalize(subject)] }
    end

    def shared_count(key)
      names = linked_names(key)
      [tasks.count { |task| names[task[:unique_id]] == normalize(task[:name]) }, names.size]
    end

    def matches?(key)
      shared, linked = shared_count(key)
      smaller = [tasks.size, linked].min
      smaller.positive? && shared >= [MIN_TASKS, smaller].min && shared.fdiv(smaller) >= MIN_SHARE
    end

    def share(key)
      shared, linked = shared_count(key)
      shared.fdiv([tasks.size, linked].min)
    end

    def normalize(name)
      name.to_s.squish.downcase
    end
  end
end
