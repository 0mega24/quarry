package plan

import (
	"context"
	"fmt"
	"io"
	"maps"
	"net/http"
	"regexp"
	"slices"
	"strconv"
	"strings"
)

// liveData is a live guest as the Proxmox API shows it, every value as a string.
type liveData struct {
	Name   string
	Node   string
	VMID   int
	Type   string // lxc or qemu
	Status string
	Pool   string
	Config map[string]string

	// Firewall is the guest's firewall options; Rules its rules in order; IPSets and Aliases its
	// own ipsets and aliases, which quarry does not have.
	Firewall map[string]string
	Rules    []map[string]string
	IPSets   []map[string]string
	Aliases  []map[string]string

	// HA is the guest's HA resource (nil: none); HARules the HA rules that name it.
	HA      map[string]string
	HARules []map[string]string

	// Jobs are the guest's replication jobs.
	Jobs []map[string]string
}

// Adopt reads the guest at target (NODE/VMID) through the API, read only, and writes its data with
// origin = "adopted" to out. name is the guest's name in the data; empty: its host name. It returns the
// live keys the data cannot express, which the file also lists at the top.
func Adopt(ctx context.Context, target, name string, out io.Writer) ([]string, error) {
	node, id, _ := strings.Cut(target, "/")
	vmid, err := strconv.Atoi(id)
	if node == "" || err != nil {
		return nil, fmt.Errorf("%q is not NODE/VMID", target)
	}
	api, err := proxmoxFromEnv()
	if err != nil {
		return nil, err
	}
	used, err := api.usedVMIDs(ctx)
	if err != nil {
		return nil, err
	}
	live, ok := used[vmid]
	if !ok {
		return nil, fmt.Errorf("no guest has VMID %d", vmid)
	}
	if live.Node != node {
		return nil, fmt.Errorf("VMID %d is on node %s, not %s", vmid, live.Node, node)
	}
	g := liveData{Name: name, Node: node, VMID: vmid, Type: live.Type, Pool: live.Pool}
	base := fmt.Sprintf("/nodes/%s/%s/%d", node, live.Type, vmid)
	if g.Config, err = getMap(ctx, api, base+"/config"); err != nil {
		return nil, err
	}
	// The cluster list lags a few seconds behind a start or stop; the guest's own status does not.
	status, err := getMap(ctx, api, base+"/status/current")
	if err != nil {
		return nil, err
	}
	g.Status = status["status"]
	if g.Name == "" {
		g.Name = g.Config[map[string]string{"lxc": "hostname", "qemu": "name"}[live.Type]]
	}
	if g.Name == "" {
		return nil, fmt.Errorf("guest %d has no name; give one", vmid)
	}
	if g.Firewall, err = getMap(ctx, api, base+"/firewall/options"); err != nil {
		return nil, err
	}
	if g.Rules, err = getList(ctx, api, base+"/firewall/rules"); err != nil {
		return nil, err
	}
	if g.IPSets, err = getList(ctx, api, base+"/firewall/ipset"); err != nil {
		return nil, err
	}
	if g.Aliases, err = getList(ctx, api, base+"/firewall/aliases"); err != nil {
		return nil, err
	}
	sid := haSID(live.Type, vmid)
	resources, err := getList(ctx, api, "/cluster/ha/resources")
	if err != nil {
		return nil, err
	}
	for _, r := range resources {
		if r["sid"] == sid {
			g.HA = r
		}
	}
	rules, err := getList(ctx, api, "/cluster/ha/rules")
	if err != nil {
		return nil, err
	}
	for _, r := range rules {
		if slices.Contains(strings.Split(r["resources"], ","), sid) {
			g.HARules = append(g.HARules, r)
		}
	}
	jobs, err := getList(ctx, api, "/cluster/replication")
	if err != nil {
		return nil, err
	}
	for _, j := range jobs {
		if j["guest"] == strconv.Itoa(vmid) {
			g.Jobs = append(g.Jobs, j)
		}
	}
	nix, unmatched := adoptData(g)
	_, err = io.WriteString(out, nix)
	return unmatched, err
}

func haSID(typ string, vmid int) string {
	if typ == "lxc" {
		return fmt.Sprintf("ct:%d", vmid)
	}
	return fmt.Sprintf("vm:%d", vmid)
}

// getMap reads an API object with its values as strings; Proxmox mixes numbers and strings.
func getMap(ctx context.Context, api proxmox, path string) (map[string]string, error) {
	var raw map[string]any
	if err := api.call(ctx, http.MethodGet, path, nil, &raw); err != nil {
		return nil, err
	}
	return strs(raw), nil
}

func getList(ctx context.Context, api proxmox, path string) ([]map[string]string, error) {
	var raw []map[string]any
	if err := api.call(ctx, http.MethodGet, path, nil, &raw); err != nil {
		return nil, err
	}
	list := make([]map[string]string, len(raw))
	for i, r := range raw {
		list[i] = strs(r)
	}
	return list, nil
}

func strs(raw map[string]any) map[string]string {
	m := make(map[string]string, len(raw))
	for k, v := range raw {
		if f, ok := v.(float64); ok {
			m[k] = strconv.FormatFloat(f, 'f', -1, 64)
		} else {
			m[k] = fmt.Sprint(v)
		}
	}
	return m
}

// adopter turns one live guest into data. It takes each config key it can express and lists every
// other one as unmatched.
type adopter struct {
	cfg       map[string]string
	used      map[string]bool
	unmatched []string
	w         nixWriter
}

// take returns a config key and marks it expressed.
func (a *adopter) take(key string) (string, bool) {
	a.used[key] = true
	v, ok := a.cfg[key]
	return v, ok
}

func (a *adopter) miss(format string, args ...any) {
	a.unmatched = append(a.unmatched, fmt.Sprintf(format, args...))
}

// fixed takes a key that must have the one value quarry writes.
func (a *adopter) fixed(key, want string) {
	if v, _ := a.take(key); v != want {
		a.miss("%s: %s; quarry sets %s", key, orUnset(v), want)
	}
}

// opts parses a Proxmox property string (a,k=v,k=v) and lists the keys not in known as unmatched.
func (a *adopter) opts(key, value, first string, known ...string) map[string]string {
	p := props(value, first)
	for _, k := range slices.Sorted(maps.Keys(p)) {
		if !slices.Contains(known, k) && k != first {
			a.miss("%s.%s: %s", key, k, p[k])
		}
	}
	return p
}

func props(value, first string) map[string]string {
	p := map[string]string{}
	for i, part := range strings.Split(value, ",") {
		k, v, ok := strings.Cut(part, "=")
		if !ok && i == 0 {
			k, v = first, part
		}
		p[k] = v
	}
	return p
}

func orUnset(v string) string {
	if v == "" {
		return "unset"
	}
	return v
}

// Keys that only Proxmox writes, or that quarry leaves to the guest: never a change.
var ignoredKeys = []string{"digest", "meta", "vmgenid", "smbios1", "lock", "sshkeys", "cipassword"}

func adoptData(g liveData) (string, []string) {
	a := &adopter{cfg: g.Config, used: map[string]bool{}}
	for _, k := range ignoredKeys {
		a.used[k] = true
	}
	w := &a.w
	kind := map[string]string{"lxc": "lxc", "qemu": "vm"}[g.Type]
	w.open(fmt.Sprintf("quarry.guests.%s = {", nixKey(g.Name)))
	w.set("origin", nixStr("adopted"))
	w.set("kind", nixStr(kind))
	w.set("node", nixStr(g.Node))
	w.set("vmid", strconv.Itoa(g.VMID))
	if kind == "lxc" {
		a.container(g.Name)
	} else {
		a.vm(g.Name)
	}
	w.set("started", strconv.FormatBool(g.Status == "running"))
	onboot, _ := a.take("onboot")
	w.set("startOnBoot", strconv.FormatBool(onboot == "1"))
	if s, ok := a.take("startup"); ok {
		a.startup(s)
	}
	tags, _ := a.take("tags")
	w.list("tags", strings.FieldsFunc(tags, func(r rune) bool { return r == ';' || r == ',' || r == ' ' }))
	if g.Pool != "" {
		w.set("pool", nixStr(g.Pool))
	}
	firewall := a.firewall(g.Firewall, g.Rules)
	for _, s := range g.IPSets {
		a.miss("firewall ipset %s: quarry has no guest ipsets", s["name"])
	}
	for _, s := range g.Aliases {
		a.miss("firewall alias %s: quarry has no guest aliases", s["name"])
	}
	a.replication(g.VMID, g.Jobs)
	a.ha(g.Name, g.HA, g.HARules)
	w.close("};")

	// Proxmox filters a NIC only with its firewall flag, so quarry sets it on all NICs or none.
	for _, k := range a.nicKeys() {
		if (props(a.cfg[k], "")["firewall"] == "1") != firewall {
			a.miss("%s.firewall: %s; quarry sets it on every NIC of a guest with a firewall", k, orUnset(props(a.cfg[k], "")["firewall"]))
		}
	}
	for _, k := range slices.Sorted(maps.Keys(a.cfg)) {
		if !a.used[k] {
			a.miss("%s: %s", k, a.cfg[k])
		}
	}
	slices.Sort(a.unmatched)

	var b strings.Builder
	fmt.Fprintf(&b, "# quarry adopt %s/%d: the live guest as quarry data.\n", g.Node, g.VMID)
	if a.unmatched != nil {
		b.WriteString("# Unmatched: live keys quarry cannot express. The import plan changes or refuses them;\n")
		b.WriteString("# change the guest (or accept the change) before adoption.\n")
		for _, u := range a.unmatched {
			fmt.Fprintf(&b, "#   %s\n", u)
		}
	}
	b.WriteString("{\n")
	b.WriteString(w.b.String())
	b.WriteString("}\n")
	return b.String(), a.unmatched
}

var (
	nicKey  = regexp.MustCompile(`^net(\d+)$`)
	diskKey = regexp.MustCompile(`^(scsi|virtio|sata|ide)(\d+)$`)
)

// nicKeys are the NIC keys in order: net0, net1, ...
func (a *adopter) nicKeys() []string {
	var keys []string
	for i := 0; ; i++ {
		k := "net" + strconv.Itoa(i)
		if _, ok := a.cfg[k]; !ok {
			break
		}
		keys = append(keys, k)
	}
	for k := range a.cfg {
		if nicKey.MatchString(k) && !slices.Contains(keys, k) {
			a.miss("%s: after a gap in the NIC numbers; quarry numbers NICs from net0", k)
			a.used[k] = true
		}
	}
	return keys
}

// number writes a config key that Proxmox defaults to def when unset.
func (a *adopter) number(key, attr, def string) {
	v, ok := a.take(key)
	if !ok {
		v = def
	}
	a.w.set(attr, v)
}

func (a *adopter) container(name string) {
	w := &a.w
	if h, _ := a.take("hostname"); h != name {
		a.miss("hostname: %s; quarry sets the guest name %s", orUnset(h), name)
	}
	if _, ok := a.cfg["cores"]; ok {
		a.number("cores", "cores", "")
	} else {
		a.used["cores"] = true
		a.miss("cores: unset (all node cores); quarry sets a number")
	}
	a.number("memory", "memoryMiB", "512")
	if _, ok := a.cfg["swap"]; !ok {
		a.miss("swap: unset (Proxmox gives 512); quarry sets a number")
	}
	a.number("swap", "swapMiB", "512")
	unpriv, _ := a.take("unprivileged")
	w.set("unprivileged", strconv.FormatBool(unpriv == "1"))
	a.fixed("features", "nesting=1")
	a.used["ostype"] = true // quarry ignores the OS type after creation
	if arch, ok := a.take("arch"); ok && arch != "amd64" {
		a.miss("arch: %s", arch)
	}
	for k, def := range map[string]string{"console": "1", "tty": "2", "cmode": "tty"} {
		if v, ok := a.take(k); ok && v != def {
			a.miss("%s: %s", k, v)
		}
	}
	root, _ := a.take("rootfs")
	p := a.opts("rootfs", root, "volume", "size")
	a.rootfs(p["volume"], p["size"], nil)

	// The provider lists mount points by number and quarry by path, so the two orders must agree.
	var paths []string
	mounts := map[string]map[string]string{}
	for i := 0; i < 256; i++ {
		k := "mp" + strconv.Itoa(i)
		v, ok := a.take(k)
		if !ok {
			continue
		}
		p := a.opts(k, v, "volume", "mp", "size", "backup")
		if strings.HasPrefix(p["volume"], "/") {
			a.miss("%s: a bind mount of %s", k, p["volume"])
			continue
		}
		paths = append(paths, p["mp"])
		mounts[p["mp"]] = p
	}
	if !slices.IsSorted(paths) {
		a.miss("mp0..: in the order %s; quarry orders mount points by path", strings.Join(paths, " "))
	}
	if len(paths) > 0 {
		w.open("mounts = {")
		for _, path := range slices.Sorted(maps.Keys(mounts)) {
			p := mounts[path]
			w.open(nixStr(path) + " = {")
			a.volume(path, p["volume"], p["size"])
			// Proxmox backs up a mount point only with backup=1.
			if p["backup"] != "1" {
				w.set("backup", "false")
			}
			w.close("};")
		}
		w.close("};")
	}

	var nics []map[string]string
	for _, k := range a.nicKeys() {
		v, _ := a.take(k)
		p := a.opts(k, v, "", "name", "bridge", "hwaddr", "ip", "gw", "mtu", "firewall", "type")
		if p["type"] != "veth" {
			a.miss("%s.type: %s", k, orUnset(p["type"]))
		}
		nics = append(nics, map[string]string{"name": p["name"], "bridge": p["bridge"], "mac": p["hwaddr"],
			"ip": a.nicIP(k, p["ip"]), "gateway": p["gw"], "mtu": p["mtu"]})
	}
	a.nics(nics)
}

func (a *adopter) vm(name string) {
	w := &a.w
	if n, _ := a.take("name"); n != name {
		a.miss("name: %s; quarry sets the guest name %s", orUnset(n), name)
	}
	a.number("cores", "cores", "1")
	a.number("memory", "memoryMiB", "512")
	if v, ok := a.take("sockets"); ok && v != "1" {
		a.miss("sockets: %s; quarry sets 1", v)
	}
	if v, ok := a.take("numa"); ok && v != "0" {
		a.miss("numa: %s", v)
	}
	// 0 is quarry's default; null leaves an unset balloon as Proxmox has it.
	switch v, ok := a.take("balloon"); {
	case !ok:
		w.set("balloonMiB", "null")
	case v != "0":
		w.set("balloonMiB", v)
	}
	// The provider writes qemu64 when no type is set, and reads an unset type as qemu64.
	if cpu, ok := a.take("cpu"); ok {
		p := a.opts("cpu", cpu, "cputype")
		w.set("cpuType", nixStr(p["cputype"]))
	} else {
		a.miss("cpu: unset (Proxmox runs kvm64); quarry sets qemu64")
	}
	agent, ok := a.take("agent")
	if !ok {
		a.miss("agent: unset; quarry sets agent=0 or 1")
	}
	p := a.opts("agent", agent, "enabled", "fstrim_cloned_disks", "type")
	if p["fstrim_cloned_disks"] == "1" || (p["type"] != "" && p["type"] != "virtio") {
		a.miss("agent: %s", agent)
	}
	w.set("guestAgent", strconv.FormatBool(p["enabled"] == "1"))
	if u, ok := a.take("ciuser"); ok && u != "root" {
		w.set("cloudInitUser", nixStr(u))
	}
	cloudInit := a.cloudInitDrive()
	if cloudInit == "" {
		w.set("cloudInit", "false")
	}
	if v, ok := a.take("vga"); ok {
		p := a.opts("vga", v, "type")
		if !slices.Contains(vgaTypes, p["type"]) {
			a.miss("vga: %s; quarry has %s", v, strings.Join(vgaTypes, ", "))
		} else {
			w.set("vga", nixStr(p["type"]))
		}
	}
	a.fixed("machine", "q35")
	a.fixed("bios", "ovmf")
	a.fixed("scsihw", "virtio-scsi-single")
	a.fixed("serial0", "socket")
	a.fixed("ostype", "l26")

	// Disks: the root is slot 0 of its bus, the others are mounts; the cloud-init drive is apart.
	var root map[string]string
	var rootKey string
	type mount struct {
		key, bus string
		slot     int
		p        map[string]string
	}
	var mounts []mount
	for _, k := range slices.Sorted(maps.Keys(a.cfg)) {
		m := diskKey.FindStringSubmatch(k)
		if m == nil {
			continue
		}
		v, _ := a.take(k)
		if k == cloudInit {
			if s, _, _ := strings.Cut(v, ":"); s != storageOf(a.cfg) {
				a.miss("%s: cloud-init drive on %s; quarry puts it on the root disk's storage", k, s)
			}
			continue
		}
		if m[1] == "ide" || strings.Contains(v, "media=cdrom") {
			a.miss("%s: %s", k, v)
			continue
		}
		p := a.opts(k, v, "volume", "size", "discard", "iothread", "ssd", "cache", "serial", "format", "backup")
		if p["discard"] != "on" {
			a.miss("%s.discard: %s; quarry sets on", k, orUnset(p["discard"]))
		}
		if p["iothread"] == "1" && m[1] == "sata" {
			a.miss("%s.iothread: 1; QEMU has no iothread for sata", k)
		}
		slot, _ := strconv.Atoi(m[2])
		if slot == 0 && root == nil {
			root, rootKey = p, k
			if p["backup"] == "0" {
				a.miss("%s.backup: 0; quarry backs up the root disk", k)
			}
			continue
		}
		mounts = append(mounts, mount{k, m[1], slot, p})
	}
	if cloudInit != "" && cloudInit != "ide2" {
		a.miss("%s: the cloud-init drive; quarry expects it on ide2", cloudInit)
	}
	if root == nil {
		a.miss("root disk: none on slot 0 of scsi, virtio or sata")
		root = map[string]string{}
	}
	bus := strings.TrimRight(rootKey, "0123456789")
	a.rootfs(root["volume"], root["size"], func() {
		if bus != "scsi" {
			w.set("bus", nixStr(bus))
		}
		a.diskOptions(root, bus)
	})
	if efi, _ := a.take("efidisk0"); efi != "" {
		p := a.opts("efidisk0", efi, "volume", "efitype", "size", "pre-enrolled-keys")
		// The provider writes pre-enrolled-keys=0 and reads an unset one as 0.
		if k := p["pre-enrolled-keys"]; k != "" && k != "0" {
			a.miss("efidisk0.pre-enrolled-keys: %s; quarry sets 0", k)
		}
		if s, _, _ := strings.Cut(p["volume"], ":"); s != storageOf(a.cfg) || p["efitype"] != "4m" {
			a.miss("efidisk0: %s; quarry puts a 4m EFI disk on the root disk's storage", efi)
		}
	} else {
		a.miss("efidisk0: unset; quarry adds an EFI disk")
	}
	// Proxmox boots scsi0 by default; quarry names another root bus in the boot order, and keeps a
	// scsi root's boot order only while the root is first.
	b, _ := a.take("boot")
	first, _, _ := strings.Cut(strings.TrimPrefix(b, "order="), ";")
	switch {
	case bus != "scsi" && b != "order="+rootKey:
		a.miss("boot: %s; quarry sets order=%s", orUnset(b), rootKey)
	case bus == "scsi" && b != "" && first != rootKey:
		a.miss("boot: %s; quarry boots the root disk %s first", b, rootKey)
	}
	if len(mounts) > 0 {
		w.open("mounts = {")
		for _, m := range mounts {
			w.open(nixStr("/mnt/"+m.key) + " = {")
			a.volume(m.key, m.p["volume"], m.p["size"])
			if m.bus != "scsi" {
				w.set("bus", nixStr(m.bus))
			}
			w.set("slot", strconv.Itoa(m.slot))
			a.diskOptions(m.p, m.bus)
			if m.p["backup"] == "0" {
				w.set("backup", "false")
			}
			w.close("};")
		}
		w.close("};")
	}

	var nics []map[string]string
	for _, k := range a.nicKeys() {
		v, _ := a.take(k)
		p := a.opts(k, v, "", "virtio", "bridge", "mtu", "firewall")
		if p["virtio"] == "" {
			a.miss("%s: %s; quarry uses the virtio model", k, v)
		}
		nic := map[string]string{"bridge": p["bridge"], "mac": p["virtio"], "mtu": p["mtu"]}
		ipk := "ipconfig" + strings.TrimPrefix(k, "net")
		ipv, ok := a.take(ipk)
		if cloudInit != "" {
			ip := a.opts(ipk, ipv, "", "ip", "gw")
			nic["ip"], nic["gateway"] = a.nicIP(ipk, ip["ip"]), ip["gw"]
		} else if ok {
			a.miss("%s: %s; quarry writes no ipconfig without a cloud-init drive", ipk, ipv)
		}
		nics = append(nics, nic)
	}
	a.nics(nics)
}

// The display types quarry has (lib/schema.nix vga).
var vgaTypes = []string{"std", "serial0", "serial1", "serial2", "serial3", "virtio", "qxl", "none"}

// cloudInitDrive is the key of the VM's cloud-init drive; empty: it has none.
func (a *adopter) cloudInitDrive() string {
	for _, k := range slices.Sorted(maps.Keys(a.cfg)) {
		if diskKey.MatchString(k) && strings.Contains(a.cfg[k], "cloudinit") {
			return k
		}
	}
	return ""
}

// startup writes the boot order; Proxmox stores only the parts that are set.
func (a *adopter) startup(s string) {
	p := a.opts("startup", s, "order", "up", "down")
	if _, ok := p["order"]; !ok {
		a.miss("startup: %s; quarry needs an order", s)
		return
	}
	a.w.open("startup = {")
	for _, k := range []string{"order", "up", "down"} {
		if v, ok := p[k]; ok {
			a.w.set(k, v)
		}
	}
	a.w.close("};")
}

// storageOf is the storage of the VM's root disk, or the container's rootfs.
func storageOf(cfg map[string]string) string {
	for _, k := range []string{"rootfs", "scsi0", "virtio0", "sata0"} {
		if v, ok := cfg[k]; ok {
			s, _, _ := strings.Cut(v, ":")
			return s
		}
	}
	return ""
}

func (a *adopter) rootfs(volume, size string, opts func()) {
	a.w.open("rootfs = {")
	a.volume("rootfs", volume, size)
	if opts != nil {
		opts()
	}
	a.w.close("};")
}

// volume writes the storage and size of a disk.
func (a *adopter) volume(what, volume, size string) {
	storage, _, _ := strings.Cut(volume, ":")
	a.w.set("storage", nixStr(storage))
	gib, ok := sizeGiB(size)
	if !ok {
		a.miss("%s.size: %s; quarry sizes disks in whole GiB", what, orUnset(size))
	}
	a.w.set("sizeGiB", strconv.Itoa(gib))
}

// diskOptions writes the VM disk options quarry has.
func (a *adopter) diskOptions(p map[string]string, bus string) {
	w := &a.w
	if p["serial"] != "" {
		w.set("serial", nixStr(p["serial"]))
	}
	if p["format"] != "" {
		w.set("format", nixStr(p["format"]))
	}
	if p["cache"] != "" {
		w.set("cache", nixStr(p["cache"]))
	}
	if p["ssd"] == "1" {
		w.set("ssd", "true")
	}
	if p["iothread"] != "1" && bus != "sata" {
		w.set("iothread", "false")
	}
}

func sizeGiB(size string) (int, bool) {
	if size == "" {
		return 0, false
	}
	n, err := strconv.ParseFloat(size[:len(size)-1], 64)
	if err != nil {
		return 0, false
	}
	gib := map[byte]float64{'K': 1.0 / (1 << 20), 'M': 1.0 / 1024, 'G': 1, 'T': 1024}[size[len(size)-1]] * n
	return int(gib), gib >= 1 && gib == float64(int(gib))
}

var ipv4 = regexp.MustCompile(`^(\d{1,3}\.){3}\d{1,3}/\d{1,2}$`)

func (a *adopter) nicIP(key, ip string) string {
	if ip != "dhcp" && !ipv4.MatchString(ip) {
		a.miss("%s.ip: %s; quarry needs dhcp or an IPv4 address with a prefix", key, orUnset(ip))
	}
	return ip
}

func (a *adopter) nics(nics []map[string]string) {
	w := &a.w
	if len(nics) == 0 {
		w.set("nics", "[ ]")
		return
	}
	w.open("nics = [")
	for _, n := range nics {
		w.open("{")
		for _, k := range []string{"name", "bridge", "mac", "ip", "gateway"} {
			if n[k] != "" {
				w.set(k, nixStr(n[k]))
			}
		}
		if n["mtu"] != "" {
			w.set("mtu", n["mtu"])
		}
		w.close("}")
	}
	w.close("];")
}

// firewall writes the guest's firewall, if it is on, and reports whether it did.
func (a *adopter) firewall(opts map[string]string, rules []map[string]string) bool {
	for _, k := range slices.Sorted(maps.Keys(opts)) {
		if !slices.Contains([]string{"enable", "policy_in", "policy_out", "digest"}, k) {
			a.miss("firewall.%s: %s", k, opts[k])
		}
	}
	if opts["enable"] != "1" {
		if len(rules) > 0 {
			a.miss("firewall: off with %d rules; quarry turns a guest's firewall on with its rules", len(rules))
		}
		return false
	}
	w := &a.w
	w.open("firewall = {")
	w.set("inputPolicy", nixStr(cmp(opts["policy_in"], "DROP")))
	w.set("outputPolicy", nixStr(cmp(opts["policy_out"], "ACCEPT")))
	if len(rules) > 0 {
		w.open("rules = [")
		for _, r := range rules {
			what := "firewall rule " + r["pos"]
			for _, k := range slices.Sorted(maps.Keys(r)) {
				if !slices.Contains([]string{"pos", "type", "action", "proto", "dport", "sport", "source", "dest",
					"macro", "iface", "comment", "enable", "digest", "log"}, k) {
					a.miss("%s.%s: %s", what, k, r[k])
				}
			}
			if r["enable"] != "1" {
				a.miss("%s: disabled; quarry turns every rule on", what)
			}
			if l := r["log"]; l != "" && l != "nolog" {
				a.miss("%s.log: %s", what, l)
			}
			w.open("{")
			keys := []string{"proto", "dport", "sport", "source", "dest", "macro", "iface", "comment"}
			if r["type"] == "group" {
				w.set("group", nixStr(r["action"]))
				keys = []string{"iface", "comment"}
			} else {
				w.set("direction", nixStr(r["type"]))
				w.set("action", nixStr(r["action"]))
			}
			for _, k := range keys {
				if r[k] != "" {
					w.set(k, nixStr(r[k]))
				}
			}
			w.close("}")
		}
		w.close("];")
	}
	w.close("};")
	return true
}

func cmp(v, def string) string {
	if v == "" {
		return def
	}
	return v
}

// replication writes the guest's replication jobs, which quarry numbers <vmid>-0, -1, ... in the
// order of replicateTo, all on one schedule.
func (a *adopter) replication(vmid int, jobs []map[string]string) {
	if len(jobs) == 0 {
		return
	}
	slices.SortFunc(jobs, func(x, y map[string]string) int { return strings.Compare(x["id"], y["id"]) })
	var targets []string
	schedule := cmp(jobs[0]["schedule"], "*/15")
	for i, j := range jobs {
		if j["id"] != fmt.Sprintf("%d-%d", vmid, i) {
			a.miss("replication %s: quarry numbers the jobs %d-0, %d-1, ...", j["id"], vmid, vmid)
		}
		if s := cmp(j["schedule"], "*/15"); s != schedule {
			a.miss("replication %s.schedule: %s; quarry runs all jobs of a guest on %s", j["id"], s, schedule)
		}
		for _, k := range slices.Sorted(maps.Keys(j)) {
			if !slices.Contains([]string{"id", "guest", "target", "type", "schedule", "jobnum", "source", "digest"}, k) {
				a.miss("replication %s.%s: %s", j["id"], k, j[k])
			}
		}
		targets = append(targets, j["target"])
	}
	a.w.list("replicateTo", targets)
	a.w.set("replicationSchedule", nixStr(schedule))
}

// ha writes the guest's HA resource and its node-affinity rule, which quarry names quarry-<name>.
func (a *adopter) ha(name string, res map[string]string, rules []map[string]string) {
	if res == nil {
		for _, r := range rules {
			a.miss("ha rule %s: the guest is not an HA resource", r["rule"])
		}
		return
	}
	for _, k := range slices.Sorted(maps.Keys(res)) {
		if !slices.Contains([]string{"sid", "state", "type", "digest"}, k) && !(slices.Contains([]string{"max_restart", "max_relocate", "failback"}, k) && res[k] == "1") {
			a.miss("ha.%s: %s", k, res[k])
		}
	}
	w := &a.w
	w.open("ha = {")
	w.set("state", nixStr(cmp(res["state"], "started")))
	for _, r := range rules {
		if r["rule"] != "quarry-"+name || r["type"] != "node-affinity" || r["resources"] != res["sid"] {
			a.miss("ha rule %s: quarry has one node-affinity rule quarry-%s for the guest alone", r["rule"], name)
			continue
		}
		for _, k := range slices.Sorted(maps.Keys(r)) {
			if !slices.Contains([]string{"rule", "type", "resources", "nodes", "strict", "digest", "order"}, k) {
				a.miss("ha rule %s.%s: %s", r["rule"], k, r[k])
			}
		}
		w.open("nodes = {")
		for _, n := range strings.Split(r["nodes"], ",") {
			node, prio, ok := strings.Cut(n, ":")
			if !ok {
				a.miss("ha rule %s: node %s has no priority; quarry gives each node one", r["rule"], node)
			}
			w.set(nixKey(node), cmp(prio, "0"))
		}
		w.close("};")
		w.set("strict", strconv.FormatBool(r["strict"] == "1"))
	}
	w.close("};")
}

// nixWriter writes indented Nix attribute sets.
type nixWriter struct {
	b     strings.Builder
	depth int
}

func (w *nixWriter) line(s string) {
	w.b.WriteString(strings.Repeat("  ", w.depth+1) + s + "\n")
}

func (w *nixWriter) set(key, value string) { w.line(key + " = " + value + ";") }
func (w *nixWriter) open(s string)         { w.line(s); w.depth++ }
func (w *nixWriter) close(s string)        { w.depth--; w.line(s) }

func (w *nixWriter) list(key string, items []string) {
	if len(items) == 0 {
		w.set(key, "[ ]")
		return
	}
	w.open(key + " = [")
	for _, s := range items {
		w.line(nixStr(s))
	}
	w.close("];")
}

var nixEscape = strings.NewReplacer(`\`, `\\`, `"`, `\"`, "${", `\${`, "\n", `\n`)

func nixStr(s string) string { return `"` + nixEscape.Replace(s) + `"` }

var nixIdent = regexp.MustCompile(`^[A-Za-z_][A-Za-z0-9_'-]*$`)

func nixKey(s string) string {
	if nixIdent.MatchString(s) {
		return s
	}
	return nixStr(s)
}
