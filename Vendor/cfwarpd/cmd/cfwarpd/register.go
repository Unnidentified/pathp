package main

import (
	"fmt"
	"os"
	"syscall"

	"github.com/Diniboy1123/usque/api"
)

// runRegister implements `cfwarpd register <identity.json> [device-name]` - mints a WARP
// identity via the embedded usque library, so no usque binary is needed.
func runRegister(args []string) int {
	if len(args) < 1 {
		fmt.Fprintln(os.Stderr, "usage: cfwarpd register <identity.json> [device-name]")
		return 2
	}
	path := args[0]
	device := ""
	if len(args) > 1 {
		device = args[1]
	}
	// create the identity 0600 from the start - it holds a private key, and the library
	// would otherwise write it umask-default (world-readable) before we could chmod.
	old := syscall.Umask(0o177)
	err := api.RegisterIdentity(path, device)
	syscall.Umask(old)
	if err != nil {
		fmt.Fprintln(os.Stderr, "register:", err)
		return 1
	}
	_ = os.Chmod(path, 0o600) // in case the file already existed with looser perms
	fmt.Println("registered a WARP identity ->", path)
	return 0
}
