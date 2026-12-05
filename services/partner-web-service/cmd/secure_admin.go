package main

import (
	"context"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5/pgxpool"

	"cosmicforge/logistics/services/partner-web-service/internal/features/admincommands"
	"cosmicforge/logistics/services/partner-web-service/internal/features/adminresources"
	"cosmicforge/logistics/shared/go/admincommand"
)

// registerSecureAdmin mounts the owner read and command routes the admin
// bridge calls (/internal/partner/v1/admin/...). Both default off.
func registerSecureAdmin(ctx context.Context, router *gin.Engine, pool *pgxpool.Pool) error {
	reads, err := adminresources.Runtime(ctx, pool)
	if err != nil {
		return err
	}
	commands, err := admincommand.Runtime(reads, admincommands.Spec(), admincommands.Executor{}, "PARTNER")
	if err != nil {
		return err
	}
	reads.RegisterOn(router.Group(""))
	commands.Register(router)
	return nil
}
