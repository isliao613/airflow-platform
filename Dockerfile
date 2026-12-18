FROM apache/airflow:3.4.1

# --- OS package CVEs --------------------------------------------------------
# Since 3.4.0 the upstream image is built on Docker Hardened Images and Debian
# 13 "trixie" (it was Debian 12 "bookworm" up to 3.3.x). apt-get still works
# in it, so this stage is unchanged; package names follow trixie's 64-bit
# time_t transition (e.g. libssl3 is now libssl3t64) if you add any here.
#
# The last Trivy scan was against apache/airflow:3.3.0 (Debian 12) and listed
# Debian-unfixed CVEs in perl, sqlite3, libxml2, openssh-client and zlib1g.
# That list does NOT carry over to the Debian 13 base: re-run Trivy against
# the built 3.4.1 image to refresh it. `apt-get upgrade` still runs so any
# patch Debian ships lands automatically on the next rebuild.
#
# Note that this makes the build non-reproducible on purpose: the same image
# tag rebuilt later can contain different package versions. Bump IMAGE_TAG in
# the Makefile whenever you want a rebuild to be distinguishable.
#
# socat backs the api-server sidecar that publishes Keycloak on 127.0.0.1:8181
# inside the pod (see apiServer.extraContainers in values.yaml). Installing it
# here avoids pulling a second image into the kind cluster just to proxy a port.
USER root
RUN apt-get update \
    && apt-get upgrade -y \
    && apt-get install -y --no-install-recommends socat \
    && apt-get autoremove -yqq --purge \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

# --- Python package CVEs ----------------------------------------------------
# No Python patch is applied any more. The 3 critical litellm CVEs this stage
# used to exist for -- CVE-2026-35030 (fixed 1.83.0), CVE-2026-42208 (fixed
# 1.83.7), CVE-2026-49468 (fixed 1.84.0) -- were a 3.3.0 problem: that
# release's constraints pinned litellm==1.82.6. 3.3.1 shipped litellm 1.85.7,
# past all three, and the 3.4.1 image does not install litellm at all
# (verified with `pip list` in the base image). `pip check` is clean on 3.4.1.
#
# If a future scan flags the bundled litellm, re-add a stage here -- and keep
# the `&& pip check` guard, which is what caught the conflict above.
USER airflow

# --- Platform content -------------------------------------------------------
# DAGs ship in the image, so the cluster needs no DAG volume, no gitSync, and
# no registry: `make load` side-loads them into kind. The SSO config
# (webserver_config.py) is NOT baked in here -- it's set via
# apiServer.apiServerConfig / webserver.webserverConfig in values.yaml
# instead, so editing it only needs `make deploy`, not a full image rebuild.
COPY --chown=airflow:root dags/ /opt/airflow/dags/
