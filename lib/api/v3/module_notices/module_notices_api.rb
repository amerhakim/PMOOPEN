module API
  module V3
    module ModuleNotices
      class ModuleNoticesAPI < ::API::OpenProjectAPI
        resources :module_notices do
          after_validation do
            authorize_by_with_raise(current_user.logged?)
          end

          route_param :id, type: Integer, desc: "Module notice ID" do
            after_validation do
              @notice = ::ModuleNotice.visible_to(current_user).find(params[:id])
            end

            get do
              ModuleNoticeRepresenter.create(@notice, current_user:, embed_links: true)
            end
          end
        end
      end
    end
  end
end
