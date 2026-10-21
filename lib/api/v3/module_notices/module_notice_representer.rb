module API
  module V3
    module ModuleNotices
      # What the notification center shows for a notice of a custom module (see ModuleNotice).
      class ModuleNoticeRepresenter < ::API::Decorators::Single
        include API::Decorators::LinkedResource
        include API::V3::Workspaces::LinkedResource
        include API::Decorators::DateProperty

        self_link title_getter: ->(*) { represented.title }

        property :id

        property :kind

        property :title

        # the page of the module to open when the notification is clicked
        property :url

        property :reason_text, as: :reasonText

        date_time_property :created_at

        associated_project

        def _type
          "ModuleNotice"
        end
      end
    end
  end
end
