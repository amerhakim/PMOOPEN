module MsProjectImport
  # Importing a file name again into a project does not start over: only what changed between the earlier version of
  # the file and this one is applied to the work packages that exist (their own edits on everything else stay).
  #
  #   task in both files, changed   -> name, dates, % complete, parent or type updated
  #   task only in the new file     -> created (under its parent)
  #   task only in the old file     -> removed, unless something depends on it (payments, logged time, tasks that are
  #                                    not part of the file): then it is kept and reported
  #   dependency added/removed/changed between tasks of the file -> created / removed / replaced
  #
  # The old file tells what the user changed in MS Project; without it (it was deleted) the new file is compared with
  # the work packages themselves. Tasks are matched by their MS Project id, remembered in MsProjectImport::TaskLink; for
  # a project imported before that existed, the old file is matched to the work packages by task name and parent.
  class SyncWorkPackagesService
    Result = Struct.new(:added, :updated, :removed, :kept, :relations_added, :relations_removed, :changed_ids, keyword_init: true)

    def initialize(project:, user:, parsed:, previous_parsed:, source_filename:)
      @project = project
      @filename = source_filename
      @creator = CreateWorkPackagesService.new(project:, user:, parsed:, source_filename:)
      @new_tasks = @creator.tasks_in_file
      @old_tasks = previous_parsed ? CreateWorkPackagesService.new(project:, user:, parsed: previous_parsed).tasks_in_file : []
      @result = Result.new(added: 0, updated: 0, removed: 0, kept: [], relations_added: 0, relations_removed: 0, changed_ids: [])
    end

    def call
      @wp_by_uid = linked_work_packages
      bootstrap_links if @wp_by_uid.empty? && @old_tasks.any?
      @old_by_uid = @old_tasks.index_by { |t| t[:unique_id] }
      @new_by_uid = @new_tasks.index_by { |t| t[:unique_id] }

      @new_tasks.each { |task| sync_task(task) }
      remove_tasks

      original_schedule = @wp_by_uid.values.index_with { |wp| captured_schedule(wp.reload) }
      sync_relations
      original_schedule.each do |wp, schedule|
        wp.reload
        wp.update_columns(schedule) if captured_schedule(wp) != schedule
      end

      store_links
      @result
    end

    private

    attr_reader :project, :creator

    def acting_user = User.system

    def linked_work_packages
      links = TaskLink.where(project_id: project.id, source_filename: @filename).includes(:work_package)
      links.each_with_object({}) { |link, map| map[link.unique_id] = link.work_package if link.work_package }
    end

    # --- tasks ---------------------------------------------------------------------------------------------------

    def values_for(task)
      {
        subject: task[:name].presence || "Untitled task",
        start_date: creator.parse_date(task[:start]),
        due_date: creator.parse_date(task[:finish] || task[:start]),
        done_ratio: creator.done_ratio_for(task),
        parent_uid: @new_by_uid.key?(task[:parent_task_unique_id]) || @old_by_uid.key?(task[:parent_task_unique_id]) ? task[:parent_task_unique_id] : nil,
        type_name: creator.type_name_for(task)
      }
    end

    def current_values(wp)
      uid_by_id = @wp_by_uid.invert.transform_keys(&:id)
      { subject: wp.subject, start_date: wp.start_date, due_date: wp.due_date, done_ratio: wp.done_ratio,
        parent_uid: uid_by_id[wp.parent_id], type_name: wp.type&.name }
    end

    def sync_task(task)
      uid = task[:unique_id]
      wp = @wp_by_uid[uid]
      if wp.nil?
        return if @old_by_uid.key?(uid) # it was in the earlier file: somebody deleted it here on purpose

        add_task(task)
      else
        update_task(wp, task, @old_by_uid[uid])
      end
    end

    def add_task(task)
      wp = creator.build_work_package(task, @wp_by_uid)
      return unless wp&.persisted?

      creator.apply_duration(wp, task)

      @wp_by_uid[task[:unique_id]] = wp
      @result.added += 1
      @result.changed_ids << wp.id
    end

    def update_task(wp, task, old_task)
      new_values = values_for(task)
      base = old_task ? values_for(old_task) : current_values(wp)
      attrs = {}
      attrs[:subject] = new_values[:subject] if new_values[:subject] != base[:subject]
      if new_values[:start_date] != base[:start_date] || new_values[:due_date] != base[:due_date]
        attrs[:start_date] = new_values[:start_date]
        attrs[:due_date] = new_values[:due_date]
      end
      if !new_values[:done_ratio].nil? && new_values[:done_ratio] != base[:done_ratio]
        attrs[:done_ratio] =
          new_values[:done_ratio]
      end
      attrs[:type] = creator.type_for(task) if new_values[:type_name] != base[:type_name]
      if new_values[:parent_uid] != base[:parent_uid]
        parent = @wp_by_uid[new_values[:parent_uid]]
        attrs[:parent] = parent unless parent == wp
      end
      duration_changed = old_task.nil? || creator.duration_days_for(old_task) != creator.duration_days_for(task)
      if attrs.empty?
        if duration_changed && creator.apply_duration(wp, task)
          @result.updated += 1
          @result.changed_ids << wp.id
        end
        return
      end

      call = WorkPackages::UpdateService.new(user: acting_user, model: wp.reload)
                                        .call(**attrs, schedule_manually: true, ignore_non_working_days: true, send_notifications: false)
      if call.success?
        creator.apply_duration(wp, task)
        @result.updated += 1
        @result.changed_ids << wp.id
      else
        Rails.logger.warn("MsProjectImport sync: could not update #{wp.id} (#{wp.subject}): #{call.errors.full_messages.join(', ')}")
      end
    end

    def remove_tasks
      gone = @old_by_uid.keys - @new_by_uid.keys
      doomed = gone.filter_map { |uid| @wp_by_uid[uid] }
      doomed_ids = doomed.map(&:id)
      doomed.sort_by { |wp| -wp.ancestors.count }.each do |wp|
        wp = WorkPackage.find_by(id: wp.id) or next
        family = [wp.id, *wp.descendants.pluck(:id)]
        blocked = (family - doomed_ids).any? ||
                  PaymentTerms::Payment.where(milestone_id: family).exists? ||
                  TimeEntry.where(work_package_id: family).exists?
        if blocked
          @result.kept << wp.subject
          next
        end

        call = WorkPackages::DeleteService.new(user: acting_user, model: wp).call
        if call.success?
          @result.removed += 1
        else
          @result.kept << wp.subject
        end
      end
      @wp_by_uid.delete_if { |_, wp| !WorkPackage.exists?(wp.id) }
    end

    # --- dependencies --------------------------------------------------------------------------------------------

    def file_relations(tasks)
      tasks.each_with_object({}) do |task, map|
        Array(task[:predecessors]).each do |entry|
          key = [entry[:predecessor_task_unique_id], entry[:successor_task_unique_id]]
          map[key] = { type: creator.normalize_schedule_type(entry[:type]), lag: creator.lag_in_days(entry[:lag]) }
        end
      end
    end

    def sync_relations
      wanted = file_relations(@new_tasks)
      before = file_relations(@old_tasks)
      have = existing_relations

      # removed: it was in the old file (or there is no old file) and is no longer wanted
      have.each do |key, relation|
        next if wanted.key?(key)
        next if @old_tasks.any? && !before.key?(key) # added by hand in OpenProject: not ours to remove

        Relations::DeleteService.new(user: acting_user, model: relation).call
        @result.relations_removed += 1
      end

      wanted.each do |(pred_uid, succ_uid), spec|
        pred = @wp_by_uid[pred_uid]
        succ = @wp_by_uid[succ_uid]
        next unless pred && succ && pred != succ

        relation = have[[pred_uid, succ_uid]]
        if relation
          same = relation.lag.to_i == spec[:lag] && relation.effective_schedule_relation_type == spec[:type]
          next if same
          next if @old_tasks.any? && before[[pred_uid, succ_uid]] == spec # not changed in the file: leave the edit made here

          Relations::DeleteService.new(user: acting_user, model: relation).call
          @result.relations_removed += 1
        elsif @old_tasks.any? && before.key?([pred_uid, succ_uid])
          next # in the old file too, and gone here: removed on purpose
        end

        create_relation(pred, succ, spec)
      end
    end

    def create_relation(pred, succ, spec)
      call = Relations::CreateService.new(user: acting_user).call(
        from: succ, to: pred, relation_type: Relation::TYPE_FOLLOWS,
        schedule_relation_type: spec[:type], lag: spec[:lag], send_notifications: false
      )
      @result.relations_added += 1 if call.success?
    end

    # follows relations between work packages of this file, keyed like the file's own entries: [predecessor uid, successor uid]
    def existing_relations
      uid_by_id = @wp_by_uid.invert.transform_keys(&:id)
      Relation.where(relation_type: Relation::TYPE_FOLLOWS, from_id: uid_by_id.keys,
                     to_id: uid_by_id.keys).index_by do |relation|
        [uid_by_id[relation.to_id], uid_by_id[relation.from_id]]
      end
    end

    def captured_schedule(wp)
      { start_date: wp.start_date, due_date: wp.due_date, duration: wp.duration, schedule_manually: wp.schedule_manually,
        ignore_non_working_days: wp.ignore_non_working_days }
    end

    # --- remembering which task is which work package ---------------------------------------------------------------

    def store_links
      TaskLink.where(project_id: project.id, source_filename: @filename).delete_all
      now = Time.current
      rows = @wp_by_uid.filter_map do |uid, wp|
        next unless @new_by_uid.key?(uid)

        { project_id: project.id, source_filename: @filename, unique_id: uid, work_package_id: wp.id, created_at: now,
          updated_at: now }
      end
      TaskLink.insert_all(rows) if rows.any?
    end

    # A project imported before links were kept: match the tasks of the earlier file to the work packages by name and
    # by the names of their parents.
    def bootstrap_links
      rows = WorkPackage.where(project_id: project.id).order(:id).pluck(:id, :parent_id, :subject)
      subject_of = rows.to_h { |id, _, subject| [id, subject.to_s.strip] }
      parent_of = rows.to_h { |id, parent_id, _| [id, parent_id] }
      by_name = rows.group_by { |_, _, subject| subject.to_s.strip }
      old_by_uid = @old_tasks.index_by { |t| t[:unique_id] }
      used = {}

      @old_tasks.each do |task|
        names = [task[:name].to_s.strip]
        parent_uid = task[:parent_task_unique_id]
        while (parent = old_by_uid[parent_uid])
          names << parent[:name].to_s.strip
          parent_uid = parent[:parent_task_unique_id]
        end

        candidate = Array(by_name[names.first]).map(&:first).find do |id|
          !used[id] && parent_chain_matches?(id, names.drop(1), subject_of, parent_of)
        end
        next unless candidate

        used[candidate] = true
        @wp_by_uid[task[:unique_id]] = WorkPackage.find(candidate)
      end
    end

    def parent_chain_matches?(id, names, subject_of, parent_of)
      current = parent_of[id]
      names.all? do |name|
        next false if current.nil? || subject_of[current] != name

        current = parent_of[current]
        true
      end
    end
  end
end
