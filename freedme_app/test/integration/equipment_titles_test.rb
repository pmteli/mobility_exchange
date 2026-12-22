require "test_helper"
require Rails.root.join("db/seeds/journeys")

class EquipmentTitlesTest < ActiveSupport::TestCase
  setup do
    load Rails.root.join("db/seeds.rb")
    JourneySeeds.load!
    @source = ListingRevision.find(Listing.find(JourneySeeds.id(1000)).current_revision_id)
  end

  def revision(title, listing: nil)
    listing ||= Listing.create!(donor_id: @source.listing.donor_id)
    ListingRevision.create!(@source.attributes.except("id", "created_at", "listing_id", "revision_no", "title").merge(
      listing_id: listing.id, revision_no: listing.revisions.maximum(:revision_no).to_i + 1, title: title))
  end

  test "different equipment gets suffixes regardless of case or surrounding spaces" do
    assert_equal "Unique Walker", revision("Unique Walker").title
    assert_equal "unique walker_1", revision("  unique walker  ").title
    assert_equal "Unique Walker_2", revision("Unique Walker").title
  end

  test "revisions of same equipment retain title and existing suffix is respected" do
    first = revision("Another Walker")
    assert_equal first.title, revision(first.title, listing: first.listing).title
    revision("Another Walker_1")
    assert_equal "Another Walker_2", revision("Another Walker").title
  end

  test "suffix fits within maximum title length" do
    revision("W" * 120)
    second = revision("W" * 120)
    assert_equal 120, second.title.length
    assert_equal "W" * 118 + "_1", second.title
  end
  test "migration renames existing duplicates and preserves occupied suffixes" do
    require Rails.root.join("db/migrate/20261215000000_make_equipment_titles_unique")
    migration = MakeEquipmentTitlesUnique.new
    connection = ApplicationRecord.connection
    migration.suppress_messages { migration.down }
    ids = [1000, 1001, 1002].map { |n| Listing.find(JourneySeeds.id(n)).current_revision_id }
    connection.execute("ALTER TABLE freedme.listing_revisions DISABLE TRIGGER freeze_submitted_revision")
    ids.zip(["Migration Walker", "Migration Walker", "Migration Walker_1"]).each do |id, title|
      connection.execute("UPDATE freedme.listing_revisions SET title = #{connection.quote(title)} WHERE id = #{connection.quote(id)}")
    end
    connection.execute("SET CONSTRAINTS ALL IMMEDIATE")
    connection.execute("ALTER TABLE freedme.listing_revisions ENABLE TRIGGER freeze_submitted_revision")
    connection.execute("SET CONSTRAINTS ALL DEFERRED")
    migration.suppress_messages { migration.up }
    assert_equal ["Migration Walker", "Migration Walker_1", "Migration Walker_2"],
      ListingRevision.where(id: ids).pluck(:title).sort
  end

  test "new donation rejects existing name before processing uploads" do
    revision("Existing Donation")
    donor = Account.find(JourneySeeds.id(1))
    before = Listing.count
    error = assert_raises(Journeys::Error) do
      Journeys::Workflow.new(donor).save_listing!({ title: "  EXISTING DONATION  ",
        description: "Test equipment", public_locality: "Fremont" })
    end
    assert_match "Please choose a different equipment name", error.message
    assert_equal before, Listing.count
  end

end
