# frozen_string_literal: true

#-- copyright
# OpenProject is an open source project management software.
# Copyright (C) the OpenProject GmbH
#
# This program is free software; you can redistribute it and/or
# modify it under the terms of the GNU General Public License version 3.
#
# OpenProject is a fork of ChiliProject, which is a fork of Redmine. The copyright follows:
# Copyright (C) 2006-2013 Jean-Philippe Lang
# Copyright (C) 2010-2013 the ChiliProject Team
#
# This program is free software; you can redistribute it and/or
# modify it under the terms of the GNU General Public License
# as published by the Free Software Foundation; either version 2
# of the License, or (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with this program; if not, write to the Free Software
# Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA  02110-1301, USA.
#
# See COPYRIGHT and LICENSE files for more details.
#++

# "Expected completion": how far through its schedule a work package should be today if everything ran exactly on plan,
# regardless of how much work has actually been reported done. It is deliberately unrelated to +done_ratio+
# (the actual, reported progress).
#
# It is computed the way MS Project computes its own % complete (see WorkPackages::ExpectedCompletionCalculator):
# in working days, and for a parent / summary task as the length-weighted average of the real tasks under it, not as
# "today's position inside the parent's overall date range" -- tasks that run one after the other would otherwise make
# a summary look far ahead of where its own tasks are.
module WorkPackages::ExpectedCompletion
  # Returns an integer 0..100, or nil if there isn't enough date information to compute it.
  def expected_completion
    calculator = WorkPackages::ExpectedCompletionCalculator.new

    if leaf?
      calculator.percent_for_span(start_date, due_date)
    else
      calculator.for_work_package(self)
    end
  end
end
