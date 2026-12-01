module CustomBranding
  # Renders our own CSS-variable overrides into the page <head>, using the
  # existing unconditional view_layouts_base_html_meta hook point (the same
  # one core uses for its own, Enterprise-gated custom style output further
  # down that template) -- entirely independent of CustomStyle/DesignColor/
  # EnterpriseToken.
  class Hooks < ::OpenProject::Hook::ViewListener
    render_on :view_layouts_base_html_meta, partial: "custom_branding/inline_css"
    # the headline and schedule of the sign-in page
    render_on :view_account_login_top, partial: "custom_branding/login_hero"
  end
end
