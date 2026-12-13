
# CASTLE Lab Scripts

This page contains automation scripts used to configure
and maintain CASTLE Lab systems.

---

## Workstation Enrollment

The CASTLE enrollment script automates the configuration
of a fresh Debian 13 lab workstation.

### Downloads

- [Workstation Enrollment Script](downloads/castle-enroll.sh)
- [CASTLE Wallpaper](downloads/castle-wallpaper.jpg)

### Requirements

- Debian 13
- Campus network connection
- Internet access
- Root access
- Authorized FreeIPA credentials

### Automated Configuration

| Component | Purpose |
| --- | --- |
| FreeIPA | Centralized authentication |
| SSSD | User authentication and lookup |
| NFS and AutoFS | Roaming home directories |
| CUPS | Centralized printing |
| Development tools | C/C++, Python and Java |
| Networking tools | Network administration |
| VS Code | Code development |
| DBeaver | Database management |
| Wallpaper | Standard lab appearance |

### Installation

Download both files and place them in the same directory.

Open a terminal in that directory and run:

```bash
chmod +x castle-enroll.sh
su
bash castle-enroll.sh
```

Enter the workstation hostname and authorized FreeIPA
credentials when prompted.

Once installation is complete, reboot the workstation.

```bash
reboot
```

### Verification

After rebooting, verify authentication, roaming home
directories, printing and installed applications.

```bash
hostname -f
systemctl is-active sssd
systemctl is-active autofs
automount -m
lpstat -p
lpstat -d
```

### Maintenance

This script should be maintained by authorized CASTLE
Lab administrators and tested before widespread deployment.
