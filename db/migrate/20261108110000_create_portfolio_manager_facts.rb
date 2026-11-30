class CreatePortfolioManagerFacts < ActiveRecord::Migration[8.1]
  # Who manages each project: the people who hold the Project Manager or the Program Manager role on it (the two are the
  # same thing for the dashboard). One row per project and manager; the dashboard joins it to the projects it shows.
  def up
    execute <<~SQL.squish
      CREATE VIEW portfolio_manager_facts AS
      SELECT DISTINCT m.project_id AS project_id,
                      u.id AS user_id,
                      TRIM(CONCAT(u.firstname, ' ', u.lastname)) AS manager_name
      FROM members m
      JOIN member_roles mr ON mr.member_id = m.id
      JOIN roles r ON r.id = mr.role_id
      JOIN users u ON u.id = m.user_id
      WHERE r.name IN ('Project Manager', 'Program Manager') AND u.type = 'User'
    SQL
  end

  def down
    execute "DROP VIEW IF EXISTS portfolio_manager_facts"
  end
end
