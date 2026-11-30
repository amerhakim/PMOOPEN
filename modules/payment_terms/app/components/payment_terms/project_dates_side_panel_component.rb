# frozen_string_literal: true

module PaymentTerms
  # "Project dates" in the side panel of the project overview, under the project attributes: the start and the end of the
  # project, and one Save button for both. Each is a date, or taken from a milestone of the project (then it follows it).
  class ProjectDatesSidePanelComponent < ApplicationComponent
    include OpPrimer::ComponentHelpers

    def initialize(project:)
      super()

      @project = project
    end

    def render?
      User.current.allowed_in_project?(:view_project_dates, @project)
    end

    private

    def dates
      @dates ||= PaymentTerms::ProjectDate.find_or_initialize_by(project: @project)
    end

    def milestones
      @milestones ||= PaymentTerms::ProjectDate.milestones_of(@project).to_a
    end

    def can_edit?
      User.current.allowed_in_project?(:edit_project_dates, @project)
    end

    def script
      <<~JS
        (function () {
          var form = document.getElementById("pd-side-form");
          if (!form || form.dataset.ready) return;
          form.dataset.ready = "1";
          var save = form.querySelector("[data-role=save]");
          ["start", "end"].forEach(function (side) {
            var box = form.querySelector("[data-side=" + side + "]");
            var date = box.querySelector("[data-role=date]");
            var select = box.querySelector("[data-role=milestone]");
            var lock = box.querySelector("[data-role=lock]");
            function mode() { var r = box.querySelector("input[type=radio]:checked"); return r ? r.value : "date"; }
            function update() {
              var byMilestone = mode() === "milestone";
              select.style.display = byMilestone ? "" : "none";
              lock.style.display = byMilestone ? "block" : "none";
              date.readOnly = byMilestone;
              if (byMilestone) {
                var chosen = select.options[select.selectedIndex];
                date.value = chosen && chosen.getAttribute("data-date") ? chosen.getAttribute("data-date") : "";
              }
            }
            Array.prototype.forEach.call(box.querySelectorAll("input[type=radio]"), function (r) { r.addEventListener("change", update); });
            select.addEventListener("change", update);
            update();
          });
          if (!save) return;
          function fields() {
            return Array.prototype.filter.call(form.querySelectorAll("input[type=date], select"), function (el) {
              return !el.disabled && el.offsetParent !== null && !el.readOnly;
            });
          }
          // Enter goes to the next field; after the last one it lands on Save. Save stores both dates at once.
          form.addEventListener("keydown", function (e) {
            if (e.key !== "Enter" || e.target === save) return;
            e.preventDefault();
            var list = fields(), at = list.indexOf(e.target);
            if (at > -1 && at < list.length - 1) list[at + 1].focus(); else save.focus();
          });
          var original = new URLSearchParams(new FormData(form)).toString();
          function dirty() { save.disabled = new URLSearchParams(new FormData(form)).toString() === original; }
          form.addEventListener("input", dirty);
          form.addEventListener("change", dirty);
          dirty();
        })();
      JS
    end
  end
end
