# Title reservations are maintained by PostgreSQL listing-revision triggers.
class EquipmentTitleClaim < ApplicationRecord
  self.table_name = "freedme.equipment_title_claims"
  self.primary_key = "normalized_title"
  belongs_to :listing
end
