module Projects
  # The "Client" list of the project creation form: a client that is not in the list can be typed while the
  # project is created. It is added to the list (once: the same name in any letter case is the same client) in
  # alphabetical position, and the project uses it.
  class NewClientOption
    FIELD_NAME = "Client".freeze

    # the Client field, when it is a list field (the form offers "New client" only then)
    def self.custom_field
      ProjectCustomField.find_by(name: FIELD_NAME, field_format: "list")
    end

    # => the option (existing or new), or nil when the name is blank or the Client list does not exist
    def self.find_or_create(name)
      name = name.to_s.squish
      field = custom_field
      return nil if name.blank? || field.nil?

      new(field, name).call
    end

    def initialize(field, name)
      @field = field
      @name = name
    end

    def call
      CustomOption.transaction do
        @field.lock! # two people adding at once must not both insert the same client
        existing || insert
      end
    end

    private

    def existing
      @field.custom_options.where("LOWER(BTRIM(value)) = ?", @name.downcase).first
    end

    def insert
      position = @field.custom_options.where("LOWER(value) < ?", @name.downcase).count + 1
      @field.custom_options.where(position: position..).update_all("position = position + 1")
      @field.custom_options.create!(value: @name, position:)
    end
  end
end
