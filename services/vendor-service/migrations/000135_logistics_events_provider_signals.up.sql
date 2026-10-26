-- Logistics signal events (mission created, rider assigned/reassigned/arrived,
-- stop completed, operational exception, returning) are projected by the
-- order service but were rejected here, so they could never be recorded.
ALTER TABLE commerce_logistics_order_events
    DROP CONSTRAINT IF EXISTS commerce_logistics_order_events_event_type_check;

ALTER TABLE commerce_logistics_order_events
    ADD CONSTRAINT commerce_logistics_order_events_event_type_check CHECK (
        event_type IN (
            'PICKED_UP','DELIVERING','DELIVERED','DELIVERY_FAILED',
            'TIMING_UPDATED','PICKUP_TIMING_UPDATED','ETA_UPDATED','TIMING_APPLIED',
            'TIMING_NO_CHANGE','TIMING_TOO_LATE','TIMING_TERMINAL','TIMING_UNKNOWN',
            'MISSION_CREATED','PROVIDER_ASSIGNED','PROVIDER_REASSIGNED','PROVIDER_ARRIVED',
            'STOP_COMPLETED','OPERATIONAL_EXCEPTION','RETURNING'
        ) OR (source = 'TAXI' AND event_type = 'IN_TRANSIT')
    );
