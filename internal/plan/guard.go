// Package plan runs quarry plan and quarry apply: it builds the OpenTofu config with Nix, plans it,
// and refuses a plan that would destroy a guest that is not retired or take over a guest by VMID.
package plan

import (
	"context"
	"crypto/tls"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"slices"
	"strings"
	"time"
)

const (
	containerType = "proxmox_virtual_environment_container"
	vmType        = "proxmox_virtual_environment_vm"
)

// resourceChange is one entry of resource_changes in `tofu show -json` of a saved plan.
type resourceChange struct {
	Type   string `json:"type"`
	Name   string `json:"name"`
	Change struct {
		Actions []string `json:"actions"`
		Before  struct {
			Disk []diskRow `json:"disk"`
		} `json:"before"`
		After struct {
			VMID int       `json:"vm_id"`
			Disk []diskRow `json:"disk"`
		} `json:"after"`
	} `json:"change"`
}

func isGuest(c resourceChange) bool {
	return c.Type == containerType || c.Type == vmType
}

// refusedDeletes names the guests the plan deletes or replaces that are not in quarry.retired.
// prevent_destroy does not cover a guest removed from the data, so this is the guard for it.
func refusedDeletes(changes []resourceChange, retired []string) []string {
	var names []string
	for _, c := range changes {
		if isGuest(c) && slices.Contains(c.Change.Actions, "delete") && !slices.Contains(retired, c.Name) {
			names = append(names, c.Name)
		}
	}
	return names
}

// takenVMIDs lists the VMIDs of new guests (not replacements) that are already in use. The provider
// takes over an existing guest when it is asked to create one with the same VMID.
func takenVMIDs(changes []resourceChange, used map[int]bool) []int {
	var ids []int
	for _, c := range changes {
		if isGuest(c) && slices.Equal(c.Change.Actions, []string{"create"}) && used[c.Change.After.VMID] {
			ids = append(ids, c.Change.After.VMID)
		}
	}
	return ids
}

func createsGuest(changes []resourceChange) bool {
	return slices.ContainsFunc(changes, func(c resourceChange) bool {
		return isGuest(c) && slices.Equal(c.Change.Actions, []string{"create"})
	})
}

// droppedDisks names the disks ("guest interface") that an update takes off a VM. The provider
// detaches such a disk, and its data goes with it: a removed mount, or one moved to another slot.
func droppedDisks(changes []resourceChange) []string {
	var dropped []string
	for _, c := range changes {
		if c.Type != vmType || !slices.Equal(c.Change.Actions, []string{"update"}) {
			continue
		}
		for _, d := range c.Change.Before.Disk {
			if !slices.ContainsFunc(c.Change.After.Disk, func(a diskRow) bool { return a.Interface == d.Interface }) {
				dropped = append(dropped, c.Name+" "+d.Interface)
			}
		}
	}
	return dropped
}

// mixesNodeNetworkAndGuests reports a plan that changes node interfaces and guests together. A node
// network reload can cut the node off while guests are created or moved on it, so the network change
// goes alone first.
func mixesNodeNetworkAndGuests(changes []resourceChange) bool {
	changed := func(c resourceChange) bool {
		return !slices.Equal(c.Change.Actions, []string{"no-op"}) && !slices.Equal(c.Change.Actions, []string{"read"})
	}
	var network, guests bool
	for _, c := range changes {
		if !changed(c) {
			continue
		}
		network = network || strings.HasPrefix(c.Type, "proxmox_network_")
		guests = guests || isGuest(c)
	}
	return network && guests
}

// proxmox is the small part of the Proxmox API that quarry calls itself; OpenTofu does the rest.
type proxmox struct {
	endpoint string
	token    string
	client   *http.Client
}

// proxmoxFromEnv uses the provider's own settings, so one set of variables serves both.
func proxmoxFromEnv() (proxmox, error) {
	endpoint, token := os.Getenv("PROXMOX_VE_ENDPOINT"), os.Getenv("PROXMOX_VE_API_TOKEN")
	if endpoint == "" || token == "" {
		return proxmox{}, errors.New("PROXMOX_VE_ENDPOINT and PROXMOX_VE_API_TOKEN are needed to call the Proxmox API")
	}
	transport, ok := http.DefaultTransport.(*http.Transport)
	if !ok {
		return proxmox{}, errors.New("default HTTP transport has an unexpected type")
	}
	transport = transport.Clone()
	if os.Getenv("PROXMOX_VE_INSECURE") == "true" {
		// The user asked for it, as for the provider: a self-signed certificate on a test cluster.
		transport.TLSClientConfig = &tls.Config{InsecureSkipVerify: true} //nolint:gosec
	}
	return proxmox{endpoint: endpoint, token: token, client: &http.Client{Transport: transport, Timeout: 30 * time.Second}}, nil
}

// call sends one API request (a form for POST) and decodes the response's data into out.
func (p proxmox) call(ctx context.Context, method, path string, form url.Values, out any) error {
	var body io.Reader
	if form != nil {
		body = strings.NewReader(form.Encode())
	}
	req, err := http.NewRequestWithContext(ctx, method, strings.TrimSuffix(p.endpoint, "/")+"/api2/json"+path, body)
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "PVEAPIToken="+p.token)
	if form != nil {
		req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	}
	resp, err := p.client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		msg, _ := io.ReadAll(io.LimitReader(resp.Body, 512))
		return fmt.Errorf("%s %s: %s %s", method, path, resp.Status, strings.TrimSpace(string(msg)))
	}
	return json.NewDecoder(resp.Body).Decode(&struct {
		Data any `json:"data"`
	}{out})
}

// usedVMIDs returns every VMID in the cluster: containers, VMs and templates on all nodes.
func (p proxmox) usedVMIDs(ctx context.Context) (map[int]bool, error) {
	var guests []struct {
		VMID int `json:"vmid"`
	}
	if err := p.call(ctx, http.MethodGet, "/cluster/resources?type=vm", nil, &guests); err != nil {
		return nil, fmt.Errorf("list guests: %w", err)
	}
	used := make(map[int]bool, len(guests))
	for _, g := range guests {
		used[g.VMID] = true
	}
	return used, nil
}
