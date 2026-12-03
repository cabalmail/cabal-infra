# ───────────────────────────────────────────────────────────────
# Builder stage: compile Xapian + dovecot-fts-flatcurve from
# pinned upstream releases
# ───────────────────────────────────────────────────────────────
# AL2023 does not ship Xapian, so we build it from source and pair
# it with the fts_flatcurve plugin. Both stages share the same
# amazonlinux:2023 base, so the dovecot-devel headers in the
# builder match the dovecot runtime in the final image and the
# Xapian runtime libs we stage out link cleanly at load time.
#
# Pinned upstream:
#   https://xapian.org (Core 1.4.31)
#   https://github.com/slusarz/dovecot-fts-flatcurve (v1.0.5)
# Licences are preserved at /usr/share/doc/{xapian,fts-flatcurve}/
# in the runtime image; see docs/operations.md.
FROM amazonlinux:2023@sha256:edd3297df7d444ab9a7896b763d5305d4bab57d2fb3943e831c1713b97d32d9d AS fts-builder

ARG XAPIAN_VERSION=1.4.31
ARG FTS_FLATCURVE_VERSION=v1.0.5
ARG FTS_FLATCURVE_COMMIT=cdfdb18a44485ea9f0a67942ffdeac319a6bdbea

# AL2023 pins $releasever to the base image's own release snapshot, so
# dnf here only ever sees the package set frozen at base-image build
# time; security updates AWS publishes later are invisible, and no
# rebuild picks them up. Track the current snapshot and upgrade first.
# The upgrade is the load-bearing half: packages that ship in the base
# (openssl-libs, glib2, ...) are named in no install line below and
# would otherwise keep the base image's versions forever.
RUN echo latest > /etc/dnf/vars/releasever \
    && dnf -y upgrade \
    && dnf install -y \
      gcc gcc-c++ make autoconf automake libtool pkgconf-pkg-config \
      dovecot dovecot-devel \
      libicu libicu-devel zlib-devel \
      tar gzip xz ca-certificates \
    && dnf clean all

# ── Xapian core ────────────────────────────────────────────────
WORKDIR /build/xapian
ADD https://oligarchy.co.uk/xapian/${XAPIAN_VERSION}/xapian-core-${XAPIAN_VERSION}.tar.xz /build/xapian/xapian.tar.xz
RUN tar -xf xapian.tar.xz --strip-components=1 \
    && rm xapian.tar.xz \
    && ./configure --prefix=/usr --libdir=/usr/lib64 \
                   --disable-static --disable-documentation \
    && make -j"$(nproc)" \
    && make install \
    && make install-strip DESTDIR=/staging \
    && install -D -m 0644 COPYING /staging/usr/share/doc/xapian/COPYING \
    && install -D -m 0644 AUTHORS /staging/usr/share/doc/xapian/AUTHORS

# Trim build-only files out of the staged tree; the runtime image
# only needs the shared library plus the licence text.
RUN rm -rf /staging/usr/include \
           /staging/usr/share/man \
           /staging/usr/share/doc/xapian-core \
           /staging/usr/lib64/pkgconfig \
           /staging/usr/lib64/cmake \
    && find /staging/usr/lib64 -name '*.la' -delete \
    && rm -f /staging/usr/bin/xapian-config \
    && rm -rf /staging/usr/bin

# ── fts_flatcurve plugin ───────────────────────────────────────
WORKDIR /build/flatcurve
ADD https://github.com/slusarz/dovecot-fts-flatcurve/archive/${FTS_FLATCURVE_COMMIT}.tar.gz /build/flatcurve/src.tar.gz
RUN tar -xzf src.tar.gz --strip-components=1 \
    && rm src.tar.gz \
    && ./autogen.sh \
    && ./configure --with-dovecot=/usr/lib64/dovecot \
    && make -j"$(nproc)" \
    && make install-strip DESTDIR=/staging \
    && install -D -m 0644 COPYING /staging/usr/share/doc/fts-flatcurve/COPYING \
    && install -D -m 0644 AUTHORS /staging/usr/share/doc/fts-flatcurve/AUTHORS \
    && { \
         echo "dovecot-fts-flatcurve"; \
         echo "  version: ${FTS_FLATCURVE_VERSION}"; \
         echo "  commit:  ${FTS_FLATCURVE_COMMIT}"; \
         echo "  source:  https://github.com/slusarz/dovecot-fts-flatcurve"; \
         echo "  licence: LGPL-2.1 (see ./COPYING)"; \
         echo; \
         echo "xapian-core"; \
         echo "  version: ${XAPIAN_VERSION}"; \
         echo "  source:  https://xapian.org/"; \
         echo "  licence: GPL-2.0-or-later (see ../xapian/COPYING)"; \
       } > /staging/usr/share/doc/fts-flatcurve/THIRD-PARTY-LICENSES

# Prune dev-only artifacts dropped by the plugin install: the
# generated config header, the aclocal macro, and the libtool .a /
# .la archives that dovecot's runtime dlopen doesn't read.
RUN rm -rf /staging/usr/local \
           /staging/usr/share/aclocal \
    && find /staging/usr/lib64/dovecot \( -name '*.a' -o -name '*.la' \) -delete


# ───────────────────────────────────────────────────────────────
# Runtime image
# ───────────────────────────────────────────────────────────────
FROM amazonlinux:2023@sha256:edd3297df7d444ab9a7896b763d5305d4bab57d2fb3943e831c1713b97d32d9d

# System packages
# Same $releasever unpinning as the other stage in this file: without
# it dnf is frozen to the base image's release snapshot.
RUN echo latest > /etc/dnf/vars/releasever \
    && dnf -y upgrade \
    && dnf install -y \
      sendmail sendmail-cf \
      dovecot \
      procmail \
      rsyslog \
      httpd-tools \
      make \
      procps-ng \
      findutils \
      awscli-2 jq \
      pip \
      libicu \
    && pip install supervisor \
    && dnf clean all \
    && sed -i 's/^UID_MAX.*/UID_MAX                 2147483647/' /etc/login.defs \
    && sed -i 's/^GID_MAX.*/GID_MAX                 2147483647/' /etc/login.defs \
    # The sendmail RPM's %post scriptlet generates a throwaway self-signed
    # cert/key here on every install; entrypoint.sh always overwrites the
    # real TLS_CERT/TLS_KEY under different filenames, so this baked-in
    # key is unused and would flag as a leaked private key.
    && rm -f /etc/pki/tls/private/sendmail.key /etc/pki/tls/certs/sendmail.pem

# Hybrid post-quantum key exchange: lead the system OpenSSL group list
# with X25519MLKEM768 (see the script for why it is done this way).
COPY shared/enable-hybrid-kex.sh           /tmp/enable-hybrid-kex.sh
RUN /tmp/enable-hybrid-kex.sh && rm /tmp/enable-hybrid-kex.sh

# Xapian runtime library + fts_flatcurve plugin .so + licences,
# staged by the builder. The plugin loads at dovecot startup once
# 90-fts.conf adds it to mail_plugins.
COPY --from=fts-builder /staging/usr/lib64/        /usr/lib64/
COPY --from=fts-builder /staging/usr/share/doc/    /usr/share/doc/

# Static dovecot configuration
COPY imap/configs/dovecot/10-auth.conf       /etc/dovecot/conf.d/10-auth.conf
COPY imap/configs/dovecot/10-mail.conf       /etc/dovecot/conf.d/10-mail.conf
COPY imap/configs/dovecot/15-mailboxes.conf  /etc/dovecot/conf.d/15-mailboxes.conf
COPY imap/configs/dovecot/20-imap.conf       /etc/dovecot/conf.d/20-imap.conf
COPY imap/configs/dovecot/auth-master.conf   /etc/dovecot/conf.d/auth-master.conf.ext
COPY imap/configs/dovecot/10-logging.conf    /etc/dovecot/conf.d/10-logging.conf
COPY imap/configs/dovecot/90-fts.conf        /etc/dovecot/conf.d/90-fts.conf
COPY imap/configs/dovecot/99-no-imaps.conf   /etc/dovecot/conf.d/99-no-imaps.conf

# PAM for dovecot (Cognito auth)
COPY imap/configs/pam/dovecot               /etc/pam.d/dovecot

# Procmail
COPY imap/configs/procmailrc                /etc/procmailrc

# Static system aliases (dynamic aliases appended at startup)
COPY shared/aliases.static                 /etc/aliases.static

# Sendmail .mc template (placeholder for cert domain)
COPY templates/imap-sendmail.mc             /etc/mail/sendmail.mc.template

# Shared scripts
COPY shared/entrypoint.sh                  /entrypoint.sh
COPY shared/generate-config.sh             /usr/local/bin/generate-config.sh
COPY shared/sync-users.sh                  /usr/local/bin/sync-users.sh
COPY shared/reconfigure.sh                 /usr/local/bin/reconfigure.sh
COPY shared/sendmail-wrapper.sh            /usr/local/bin/sendmail-wrapper.sh
COPY shared/sendmail-restart-lib.sh        /usr/local/bin/sendmail-restart-lib.sh
COPY shared/prepare-sendmail.sh            /usr/local/bin/prepare-sendmail.sh

# Static + dynamic alias assembly (imap only): called by both
# prepare-sendmail.sh at startup and reconfigure.sh on every regeneration.
COPY shared/assemble-aliases.sh            /usr/local/bin/assemble-aliases.sh

# Clears the planned-maintenance SSM flag once Dovecot is serving (imap only).
COPY shared/clear-maintenance.sh           /usr/local/bin/clear-maintenance.sh

# Shared skeleton (spool permissions, stale-file shed, polling loop) sourced
# by all three shell spool-drain daemons below.
COPY shared/spool-drain-lib.sh             /usr/local/bin/spool-drain-lib.sh

# Push wake signals (imap only): the :0c recipe in procmailrc spools one
# JSON signal per local delivery via push-enqueue.sh; the push-spool-drain
# supervisord program forwards the spool to SQS with the task-role
# credentials the per-user delivery agents deliberately never see.
COPY shared/push-enqueue.sh                /usr/local/bin/push-enqueue.sh
COPY shared/push-spool-drain.sh            /usr/local/bin/push-spool-drain.sh

# Pending-address confirmation (docs/1.x/browser-extension-plan.md, Phase
# 3.1.d): procmail recipes generated into /etc/procmail-pending.rc spool a
# signal via confirm-cabal-address; the confirm-spool-drain.sh supervisord
# program clears the DynamoDB `pending` flag with the task-role credentials
# the per-user delivery agents deliberately never see.
COPY shared/confirm-cabal-address          /usr/local/bin/confirm-cabal-address
COPY shared/confirm-spool-drain.sh         /usr/local/bin/confirm-spool-drain.sh

# User-mail-rules compiler (imap only, docs/1.x/user-mail-rules-plan.md):
# compiles the cabal-user-rules table into /etc/procmail-user/<user>.rc on
# every reconfigure. The fixture + golden pair ships in the image so the
# self-test can also gate container start-up (prepare-sendmail.sh); the
# build-time run below fails the image build on any compiler regression.
COPY shared/compile-user-rules.py          /usr/local/bin/compile-user-rules.py
COPY shared/compile-user-rules-selftest.py /usr/local/bin/compile-user-rules-selftest.py
# Phase 2b delivery helpers the compiled recipes exec: flagged Maildir
# delivery (cur/ with :2,<flags>, which procmail cannot write natively)
# and the X-Loop-guarded forward (the formail|sendmail pipeline lives in
# the helper because SHELL=/usr/bin/false forbids inline pipelines).
COPY shared/cabal-maildir-deliver.sh       /usr/local/bin/cabal-maildir-deliver.sh
COPY shared/cabal-rules-forward.sh         /usr/local/bin/cabal-rules-forward.sh
COPY shared/cabal-forward-drain.sh         /usr/local/bin/cabal-forward-drain.sh
COPY shared/cabal-append-drain.py          /usr/local/bin/cabal-append-drain.py
# Header filter the first procmailrc recipe runs: records the TLS session
# of the internet hop into smtp-in (docs/inbound-tls.md).
COPY shared/cabal-transport-stamp.py       /usr/local/bin/cabal-transport-stamp.py
COPY shared/cabal-rules-reply.sh           /usr/local/bin/cabal-rules-reply.sh
COPY shared/test/compile-user-rules/fixture-rules.json \
     /usr/local/share/cabal/compile-user-rules/fixture-rules.json
COPY shared/test/compile-user-rules/golden.rc \
     /usr/local/share/cabal/compile-user-rules/golden.rc
RUN chmod +x /usr/local/bin/compile-user-rules.py \
             /usr/local/bin/compile-user-rules-selftest.py \
             /usr/local/bin/cabal-append-drain.py \
             /usr/local/bin/cabal-transport-stamp.py \
             # No .sh suffix, so the blanket *.sh chmod below misses it.
             /usr/local/bin/confirm-cabal-address \
    && mkdir -p /etc/procmail-user \
    # Baked empty so /etc/procmailrc's INCLUDERC resolves even before the
    # first generate-config.sh run replaces it with the real rule set.
    && install -m 0644 /dev/null /etc/procmail-pending.rc \
    && /usr/local/bin/compile-user-rules-selftest.py

# Rsyslog config (ships sendmail logs to /var/log/maillog for CloudWatch)
COPY shared/rsyslog-mail.conf              /etc/rsyslog.conf

# Supervisord config
COPY imap/supervisord.conf                 /etc/supervisord.conf

RUN chmod +x /entrypoint.sh /usr/local/bin/*.sh \
    && ldconfig

# 993 is not exposed: the IMAPS listener is switched off in
# conf.d/99-no-imaps.conf and no security group admits the port.
EXPOSE 143 25

ENTRYPOINT ["/entrypoint.sh"]
