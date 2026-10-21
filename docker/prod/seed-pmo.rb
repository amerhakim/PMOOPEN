# Seeds the database like db/seeds.rb, except for the demo projects: a PMO installation does not want sample projects,
# and they cannot be created before the PMO migrations have added the tables their modules need.
Seeder.log_to_stdout!

class PmoRootSeeder < RootSeeder
  private

  def seed_demo_data
    print_status "*** Skipping demo data"
  end
end

PmoRootSeeder.new(raise_on_unknown_language: true).seed!
