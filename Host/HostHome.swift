import Foundation

/// What runs in the VM is kept from this Mac's own programs and from the network at home (ADR 0114).
/// Lima gives a VM the Mac's way out, and with it everything the Mac reaches: what listens on its
/// loopback, a router's page, a disk on the network. An app that is on the internet may be taken over by
/// a visitor, and must not lead there. The person can open it, for a model or a database on the Mac.
///
/// The wall is a table of nftables in the VM, of its own beside Docker's rules, put up by systemd before
/// Docker starts and again by the helper at every start. Containers cannot change it.
extension HostService {
    /// The person's choice; replies when it holds, or why it does not.
    func setReachesHome(_ on: Bool, _ done: @escaping (String?) -> Void) {
        let refused: String? = locked {
            if busy { return "Servera Host is busy with another step" }
            guard status.phase != .none else { return "This Mac is not a server" }
            busy = true
            return nil
        }
        if let refused { return done(refused) }
        queue.async {
            defer { self.locked { self.busy = false } }
            let before = self.locked { () -> Bool? in
                defer { (self.status.reachesHome, self.homeKept) = (on, false) }
                return self.status.reachesHome
            }
            // One that is off is told when it starts, one that does not answer just now with the next look.
            let why = self.vmRunning() ? self.keepHome() : nil
            self.locked {
                if why != nil { self.status.reachesHome = before }
                self.saveLocked()
            }
            done(why)
        }
    }

    /// Puts the wall up, or takes it down where the person said so; the VM runs. Says why it could not.
    /// `again`: it holds already, and only what is open in it may have moved. `joining`: the command that is
    /// about to make it a server, whose address nothing in the VM knows yet.
    @discardableResult
    func keepHome(again: Bool = false, joining: String? = nil) -> String? {
        let st = currentStatus()
        let ok = lima(["shell", vm, "--", "sudo", "bash", "-c", st.reachesHome == true ? Self.wallDown : Self.wallUp(for: exceptions(st, joining: joining), joins: st.mode == .node)], quiet: true) == 0
        if again, !ok { return nil } // it stands as it did
        locked {
            homeKept = ok
            status.homeProblem = ok ? nil : "Apps may still reach this Mac: it could not be changed"
        }
        return ok ? nil : "It could not be changed in the VM"
    }

    /// What the VM itself needs at home: the installation it is a server of, when that is at home too,
    /// and what a development build installs from.
    private func exceptions(_ st: HostStatus, joining: String?) -> [String] {
        // The app may reach the installation at another address than the server does.
        let dialled = joining?.firstMatch(of: /https?:\/\/[A-Za-z0-9.-]+(:[0-9]+)?/).map { String($0.0) }
        var addresses = st.mode == .node ? [st.installationURL, dialled].compactMap { $0 } : []
        #if DEBUG
        if let dev = locked({ dev }) { addresses += [dev.installer, dev.images, dev.names] }
        #endif
        let ends = addresses.compactMap { address -> String? in
            guard let url = URL(string: address), var host = url.host(), host.wholeMatch(of: /[A-Za-z0-9.-]+/) != nil else { return nil }
            if host.hasSuffix(".localhost") { host = "host.lima.internal" }
            return "\(host):\(url.port ?? (url.scheme == "http" ? 80 : 443))"
        }
        return Array(Set(ends)).sorted()
    }

    /// Private, shared (Tailscale) and link-local addresses. Not 198.18.0.0/15: some VPN programs answer
    /// every name on the Mac with an address from there, and the VM would be without internet.
    private static let homes = "10.0.0.0/8, 100.64.0.0/10, 169.254.0.0/16, 172.16.0.0/12, 192.168.0.0/16"

    /// Changes nothing where it stands already as it should.
    private static func wallUp(for exceptions: [String], joins: Bool) -> String {
        """
        set -e
        # Where a name is now. While it has no answer, where it was: one that never had any is left out,
        # and asked for again.
        rules() {
          for end in "$@"; do
            found=$(timeout 3 getent ahostsv4 "${end%:*}" | awk '{print $1}' | sort -u)
            if [ -n "$found" ]; then
              for ip in $found; do echo "    ip daddr $ip tcp dport ${end##*:} return # $end"; done
            elif [ -e /etc/servera-home.nft ]; then
              awk -v end="$end" '$NF == end' /etc/servera-home.nft
            fi
          done
        }
        # Where the agent dials: what it was joined with, and where it followed an installation that moved.
        ends="\(exceptions.joined(separator: " "))"
        dialled() {
          grep -E '^SERVERA_SERVER_URL=' /opt/servera/.env 2>/dev/null || true
          grep -oE '"(url|fallback)": *"[^"]+"' /var/lib/servera/server-url.json 2>/dev/null || true
        }
        for url in $(\(joins ? "dialled" : "true") | grep -oE '(http|ws)s?://[A-Za-z0-9.-]+(:[0-9]+)?'); do
          # A home that moved is on the mesh, which never was the Mac's network.
          case $url in *://10.127.*) continue ;; esac
          end=${url#*://}
          case $url in *://*:*) ;; http:*|ws:*) end=$end:80 ;; *) end=$end:443 ;; esac
          ends="$ends $end"
        done
        open=$(rules $(echo $ends | tr ' ' '\\n' | sort -u))
        # The Mac's own way out, where that is a proxy: for the VM itself, not for what runs in it. An app
        # would reach through it whatever the proxy does.
        proxies=$(grep -iE '^(https?|ftp|all)_proxy=' /etc/environment | grep -oE '://([^@/"]*@)?[A-Za-z0-9.-]+:[0-9]+' | sed -E 's|^://([^@]*@)?||' | sort -u || true)
        proxy=$(rules $proxies)
        new=$(mktemp)
        cat > "$new" <<WALL
        # Written by Servera Host. Apps on this Mac do not reach the Mac itself or its network.
        table inet servera_home
        delete table inet servera_home
        table inet servera_home {
          chain wall {
            # Only what leaves the VM: its containers and the mesh have private addresses too.
            oifname != "e*" return
            ct direction reply return
            # Lima answers names and leases at the VM's own gateway.
            ip daddr 192.168.5.0/24 meta l4proto { tcp, udp } th dport { 53, 67 } return
        $open
            ip daddr { \(homes) } reject with icmpx type admin-prohibited
            ip6 daddr { fc00::/7, fe80::/10 } meta l4proto { tcp, udp } reject with icmpx type admin-prohibited
          }
          chain out {
            type filter hook output priority -10;
            # Servera Host's own way in. Its connection may be older than the kernel's list of
            # connections, which then takes the VM for the one that opened it.
            ip daddr 192.168.5.0/24 tcp sport 22 return
            \(joins ? "udp dport 51820 return" : "")
        $proxy
            jump wall
          }
          chain through {
            type filter hook forward priority -10;
            jump wall
          }
        }
        WALL
        if cmp -s "$new" /etc/servera-home.nft && nft list table inet servera_home >/dev/null 2>&1; then rm "$new"; exit 0; fi
        nft -c -f "$new"
        cat > /etc/systemd/system/servera-home.service <<'UNIT'
        [Unit]
        Description=Apps do not reach the Mac or its network
        DefaultDependencies=no
        After=local-fs.target
        Before=network-pre.target docker.service
        Wants=network-pre.target
        [Service]
        Type=oneshot
        RemainAfterExit=yes
        ExecStart=/usr/sbin/nft -f /etc/servera-home.nft
        [Install]
        WantedBy=sysinit.target
        UNIT
        systemctl daemon-reload
        systemctl enable --quiet servera-home.service
        install -m 644 "$new" /etc/servera-home.nft
        rm "$new"
        nft -f /etc/servera-home.nft
        """
    }

    private static let wallDown = """
        set -e
        if [ -e /etc/systemd/system/servera-home.service ]; then systemctl disable --quiet servera-home.service; fi
        rm -f /etc/systemd/system/servera-home.service /etc/servera-home.nft
        systemctl daemon-reload
        if nft list table inet servera_home >/dev/null 2>&1; then nft delete table inet servera_home; fi
        """
}
