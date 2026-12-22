require "test_helper"

class EquipmentHelperTest < ActionView::TestCase
  include ApplicationHelper
  include EquipmentHelper

  test "ZIP-only and combined locations use consistent town ZIP labels" do
    assert_equal "Fremont, 94536", equipment_location_label("94536")
    assert_equal "Fremont, 94536", equipment_location_label("94536 — Fremont")
    assert_equal "Fremont, 94536", equipment_location_label("Fremont (94536)")
  end

  test "town-only locations use a matching stored ZIP" do
    assert_equal "Fremont, 94536", equipment_location_label("fremont", service_area: ServiceArea.new(zip_code: "94536"))
  end

  test "unrelated legacy fallback ZIP is not attributed to a different town" do
    assert_equal "San Jose, ZIP not provided", equipment_location_label("San Jose", service_area: ServiceArea.new(zip_code: "94536"))
    assert_equal "Town not provided, 00000", equipment_location_label("00000")
  end
end
