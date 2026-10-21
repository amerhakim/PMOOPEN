Rails.application.routes.draw do
  resource :custom_branding, only: %i[show update], controller: "custom_branding"
  get "custom_branding/logo", to: "custom_branding#logo", as: "custom_branding_logo"
  get "custom_branding/login_assets/:name", to: "custom_branding#login_asset", as: "custom_branding_login_asset",
                                            constraints: { name: /[\w\-.]+/ }
end
