# Custom Samba AD Domain Controller Image
# Based on Ubuntu 26.04 LTS with Samba 4.23.x
#
# Fixes issues with the nowsci/samba-domain image:
# - Race condition during domain provisioning (samba starts twice)
# - Proper detection of existing domain data
# - Clean service startup sequencing via supervisor
#
# Base image choice (reviewed 2026-12-17). Upstream Samba supports exactly
# three series: 4.25 (current stable), 4.24 (maintenance) and 4.23 (security
# fixes until 2027-03). Everything older is end of life. What the candidate
# bases actually ship:
#
#   ubuntu:22.04   samba 4.15.13   END OF LIFE upstream   <- was here
#   ubuntu:24.04   samba 4.19.5    end of life upstream
#   debian:13      samba 4.22.11   end of life upstream
#   ubuntu:26.04   samba 4.23.6    SUPPORTED upstream     <- now here
#
# 26.04 is the only base shipping a Samba on a supported upstream branch, and
# it is an LTS, so it also keeps getting distro security updates. No distro
# ships 4.25 yet.
#
# This also fixes a real defect. Samba 4.15's internal DNS signs its replies
# in a way BIND 9.18's nsupdate refuses to verify, so `samba_dnsupdate` would
# apply a record change correctly and then report it as a failure:
#   ; TSIG error with server: tsig verify failure
# The update landed every time; only the reply verification failed. Harmless
# day to day, because samba_dnsupdate is a no-op when nothing needs changing,
# but it turns a success into a reported failure exactly when a record IS
# being changed, which is when you most need to trust the output.

FROM ubuntu:26.04

LABEL maintainer="Proxmox Lab"
LABEL description="Samba Active Directory Domain Controller"

# Prevent interactive prompts during package installation
ENV DEBIAN_FRONTEND=noninteractive

# Install Samba AD DC and dependencies
RUN apt-get update && apt-get install -y \
    samba \
    # The AD DC daemon is NOT in the `samba` package on 26.04. Debian and
    # Ubuntu split it out: `samba` now ships only smbd/nmbd/eventlogadm, and
    # without samba-ad-dc there is no /usr/sbin/samba at all, so
    # samba-wrapper.sh dies instantly with "not found" and the container never
    # becomes a DC. Both 22.04 and 24.04 still bundled it, which is exactly why
    # this bites on the way up. samba-ad-provision carries the provisioning
    # templates that `samba-tool domain provision` needs.
    samba-ad-dc \
    samba-ad-provision \
    samba-dsdb-modules \
    samba-vfs-modules \
    winbind \
    libpam-winbind \
    libnss-winbind \
    krb5-user \
    krb5-kdc \
    ldb-tools \
    ldap-utils \
    dnsutils \
    # Diagnostics. Both were missing at the moment they were needed:
    #   smbclient                   the only way to prove a DC actually serves
    #                               SYSVOL/NETLOGON over SMB; without it a
    #                               replica's share cannot be checked at all.
    #   libsasl2-modules-gssapi-mit without it `ldapsearch -Y GSSAPI` fails with
    #                               "Unknown authentication method (-6)", which
    #                               looks exactly like a broken DC and is not.
    smbclient \
    libsasl2-modules-gssapi-mit \
    supervisor \
    netcat-openbsd \
    procps \
    net-tools \
    iputils-ping \
    python3 \
    python3-setproctitle \
    && rm -rf /var/lib/apt/lists/*

# Create necessary directories
RUN mkdir -p /var/lib/samba/private \
    && mkdir -p /var/log/samba \
    && mkdir -p /var/log/supervisor \
    && mkdir -p /etc/krb5

# Copy configuration files
COPY supervisord.conf /etc/supervisor/conf.d/supervisord.conf
COPY entrypoint.sh /entrypoint.sh
COPY samba-wrapper.sh /samba-wrapper.sh

RUN chmod +x /entrypoint.sh /samba-wrapper.sh

# Samba AD DC ports
# DNS: 53, Kerberos: 88, LDAP: 389, LDAPS: 636, SMB: 445
# Global Catalog: 3268, 3269
# RPC: 135, 49152-65535
EXPOSE 53 88 389 636 445 3268 3269 135

# Health check - verify LDAP is responding
HEALTHCHECK --interval=30s --timeout=10s --start-period=120s --retries=3 \
    CMD nc -z localhost 389 || exit 1

VOLUME ["/var/lib/samba", "/etc/krb5"]

ENTRYPOINT ["/entrypoint.sh"]
