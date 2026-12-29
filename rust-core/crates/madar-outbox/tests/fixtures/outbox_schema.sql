CREATE TABLE outbox (
  seq             INTEGER PRIMARY KEY AUTOINCREMENT,  -- global FIFO order
  id              TEXT NOT NULL UNIQUE,               -- client-minted uuid (dedups enqueue)
  op_type         TEXT NOT NULL,                      -- create_order | void_order | open_till | ...
  idempotency_key TEXT NOT NULL,                      -- in-body exactly-once token (dedups on the server)
  payload         TEXT NOT NULL,                      -- canonical request JSON
  event_at        TEXT NOT NULL,                      -- client real-event time (RFC3339)
  enqueued_at     TEXT NOT NULL,
  status          TEXT NOT NULL DEFAULT 'pending',    -- pending|inflight|acked|dead
  attempts        INTEGER NOT NULL DEFAULT 0,
  last_error      TEXT,
  server_id       TEXT,                               -- set on ack
  depends_on_seq  INTEGER,                            -- gate dependents (e.g. order after its open_till)
  next_attempt_at INTEGER NOT NULL DEFAULT 0,         -- epoch ms backoff gate (0 = ready now)
  synced_at       INTEGER,                            -- epoch ms when acked (recovery-log retention)
  user_id         TEXT,                               -- teller who enqueued (drain scopes to JWT holder)
  clock_offset_ms INTEGER,                            -- device→server skew at enqueue (correct-at-sync)
  shift_id        TEXT                                -- LEGACY (<= v0.6): never written since the tills rework
, till_id TEXT, device_id TEXT, entity_type TEXT, entity_id TEXT, refused_cap TEXT, failing_since INTEGER, enq_wall_ms INTEGER, enq_boot_ms INTEGER);
CREATE INDEX outbox_status_seq ON outbox(status, seq);
CREATE INDEX outbox_due ON outbox(status, next_attempt_at, seq);
CREATE INDEX outbox_till_seq ON outbox(till_id, status, seq);
CREATE INDEX outbox_entity ON outbox(entity_type, entity_id, status);
CREATE INDEX outbox_dep ON outbox(depends_on_seq);
