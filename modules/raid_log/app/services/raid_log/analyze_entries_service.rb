require "timeout"

module RaidLog
  # "Study the work packages": the drafts come from WorkPackageAnalyzer (real data, instant). Optionally the local
  # AI rewrites the wording of the top drafts, within a hard time limit; if it is slow or unavailable the drafts
  # keep their own text. Never saves anything.
  class AnalyzeEntriesService
    AI_TIMEOUT = 100
    AI_ITEMS = 5

    def initialize(project:, use_ai: false, client: OllamaClient.new)
      @project = project
      @use_ai = use_ai
      @client = client
    end

    def call
      drafts = WorkPackageAnalyzer.new(@project).call
      return ServiceResult.failure(message: I18n.t("raid_log.errors.nothing_to_report")) if drafts.empty?

      ai_note = polish(drafts) if @use_ai
      entries = drafts.filter_map { |draft| to_entry(draft) }
      ServiceResult.success(result: { entries:, ai_note: })
    end

    private

    def to_entry(draft)
      type = Type.find_by(name: draft.type_name)
      return nil unless type

      entry = LogTypeFields.normalize_entry(
        { "subject" => draft.subject, "description" => draft.description }.merge(draft.fields), type
      )
      entry&.merge(type_name: draft.type_name)
    end

    def polish(drafts)
      top = drafts.first(AI_ITEMS)
      items = top.each_with_index.map do |d, i|
        { id: i, type: d.type_name, subject: d.subject, facts: d.description.lines.first(3).join.strip }
      end
      answer = Timeout.timeout(AI_TIMEOUT) { @client.generate(prompt(items), format: "json") }
      parsed = JSON.parse(answer)
      Array(parsed["items"] || parsed).each do |item|
        draft = top[item["id"].to_i] if item.is_a?(Hash)
        next unless draft

        bullets = draft.description.lines.select { |l| l.start_with?("•") }.join
        text = item["description"].to_s.strip
        if text.present?
          draft.description = [text.presence || draft.description.lines.first.to_s.strip,
                               bullets.presence].compact.join("\n")
        end
        if draft.type_name == "Risk" && item["mitigation"].present?
          draft.fields["Mitigation Action"] =
            item["mitigation"].to_s.strip
        end
      end
      I18n.t("raid_log.analyze.ai_used")
    rescue Timeout::Error, OllamaClient::Error, JSON::ParserError, TypeError
      I18n.t("raid_log.analyze.ai_skipped")
    end

    def prompt(items)
      <<~PROMPT
        You help a project manager write RAID log entries from facts about their project's work packages.
        For each item write "description": ONE clear sentence (max 35 words) that states the problem and its effect, using only the facts given.
        For items of type Risk also write "mitigation": one short sentence (max 20 words) with a concrete next step.
        Do not invent names, dates or numbers. Respond with ONLY JSON: {"items": [{"id": 0, "description": "...", "mitigation": "..."}]}
        Items: #{items.to_json}
      PROMPT
    end
  end
end
