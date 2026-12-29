-- FR017: first approval per listing, one event of each kind per request.
WITH approvals AS (
  SELECT DISTINCT ON (r.listing_id) r.id AS revision_id, v.reviewed_at AS happened
  FROM freedme.listing_reviews v JOIN freedme.listing_revisions r ON r.id=v.revision_id
  WHERE v.decision='approved'
  ORDER BY r.listing_id, v.reviewed_at, r.revision_no
), events AS (
  SELECT happened, 'Equipment donated' AS metric, revision_id, NULL::uuid AS recipient, NULL::uuid AS actor, NULL::text AS picked_up
  FROM approvals
  UNION ALL
  SELECT requested_at, 'Equipment requested', revision_id, requester_id, requester_id,
    CASE WHEN EXISTS (SELECT FROM freedme.exchange_events h WHERE h.exchange_id=e.id
      AND h.event_type='handoff_confirmed' AND h.actor_id IN (e.requester_id,e.donor_id)
      AND h.occurred_at < :end_at) THEN 'Yes' ELSE 'No' END
  FROM freedme.exchanges e WHERE requested_at >= :start_at AND requested_at < :end_at
  UNION ALL
  SELECT h.occurred_at, 'Confirmed pickups', e.revision_id, e.requester_id, h.actor_id, NULL
  FROM freedme.exchanges e
  JOIN LATERAL (
    SELECT occurred_at, actor_id FROM freedme.exchange_events
    WHERE exchange_id=e.id AND event_type='handoff_confirmed' AND actor_id IN (e.requester_id,e.donor_id)
    ORDER BY occurred_at,id LIMIT 1
  ) h ON true
  UNION ALL
  SELECT e.closed_at, 'Cancellations', e.revision_id, e.requester_id,
    (SELECT actor_id FROM freedme.exchange_events WHERE exchange_id=e.id AND event_type='cancelled'
     ORDER BY occurred_at,id LIMIT 1), NULL
  FROM freedme.exchanges e WHERE e.state='cancelled'
), activity AS (
  SELECT t.happened, t.metric, r.title, c.name AS category, concat_ws(', ',s.city,s.zip_code) AS location,
    CASE r.offer_kind WHEN 'gift' THEN 'Gift' WHEN 'loan' THEN 'Loan' END AS offer, t.picked_up,
    donor.display_name AS donor_name, recipient.display_name AS recipient_name, actor.display_name AS member_name
  FROM events t JOIN freedme.listing_revisions r ON r.id=t.revision_id
  JOIN freedme.listings l ON l.id=r.listing_id
  JOIN freedme.equipment_configurations cfg ON cfg.id=r.configuration_id
  JOIN freedme.categories c ON c.id=cfg.category_id
  JOIN freedme.service_areas s ON s.id=r.service_area_id
  JOIN freedme.accounts donor ON donor.id=l.donor_id
  LEFT JOIN freedme.accounts recipient ON recipient.id=t.recipient
  LEFT JOIN freedme.accounts actor ON actor.id=t.actor
  UNION ALL
  SELECT a.created_at,'New sign-ups',NULL,NULL,a.public_locality,NULL,NULL,NULL,NULL,a.display_name
  FROM freedme.accounts a
  WHERE EXISTS (SELECT FROM freedme.account_roles WHERE account_id=a.id AND role IN ('donor','recipient','caregiver'))
    AND NOT EXISTS (SELECT FROM freedme.staff_credentials WHERE account_id=a.id)
)
SELECT * FROM activity WHERE happened >= :start_at AND happened < :end_at
ORDER BY happened, metric, title, member_name
