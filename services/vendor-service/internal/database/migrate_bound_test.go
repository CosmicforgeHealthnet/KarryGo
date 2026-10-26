package database

import "time"

// migrationReplayTimeout bounds tests that apply or unwind the whole migration
// chain. The chain grows with every section, so one shared, generous bound
// replaces per-test limits sized for an earlier, shorter chain.
const migrationReplayTimeout = 10 * time.Minute
