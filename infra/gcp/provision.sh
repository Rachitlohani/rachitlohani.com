#!/usr/bin/env bash
# One-time (idempotent) setup for hosting rachitlohani.com on GCP.
#
# Reuses the existing global HTTPS load balancer in the qubere-demo project
# (the one serving deck.qubere.ai) so there is no second load balancer to pay
# for. Adds: a bucket, a backend bucket, a managed certificate, host rules, a
# port-80 -> https redirect, and a narrowly-scoped deploy service account.
# Does NOT touch DNS and does NOT create the Cloud Build trigger (see trigger.sh).
set -euo pipefail

PROJECT="${GCP_PROJECT_ID:-qubere-demo}"
APEX="${SITE_APEX:-rachitlohani.com}"
WWW="www.${APEX}"
BUCKET="${SITE_BUCKET:-${PROJECT}-rachitlohani-site}"
BACKEND="rachitlohani-site-backend"
CERT="${SITE_CERT:-rachitlohani-site-cert}"
URL_MAP="${URL_MAP:-qubere-sales-deck-url-map}"
HTTPS_PROXY="${HTTPS_PROXY_NAME:-qubere-sales-deck-https-proxy}"
ADDRESS="${ADDRESS_NAME:-qubere-sales-deck-ip}"
DEPLOYER="rachitlohani-site-deployer"
DEPLOYER_EMAIL="${DEPLOYER}@${PROJECT}.iam.gserviceaccount.com"
PROJECT_NUMBER="$(gcloud projects describe "${PROJECT}" --format='value(projectNumber)')"
HTTPS_LB_SA="service-${PROJECT_NUMBER}@https-lb.iam.gserviceaccount.com"

exists() { "$@" >/dev/null 2>&1; }

# --- bucket (private; only the load balancer can read it) -------------------
exists gcloud storage buckets describe "gs://${BUCKET}" --project="${PROJECT}" ||
  gcloud storage buckets create "gs://${BUCKET}" --project="${PROJECT}" \
    --location=US --uniform-bucket-level-access
gcloud storage buckets update "gs://${BUCKET}" --project="${PROJECT}" \
  --web-main-page-suffix=index.html --public-access-prevention

# --- build-source bucket: where `gcloud builds submit` stages source for manual deploys ---
SRC_BUCKET="${SITE_SRC_BUCKET:-${BUCKET}-build-src}"
exists gcloud storage buckets describe "gs://${SRC_BUCKET}" --project="${PROJECT}" ||
  gcloud storage buckets create "gs://${SRC_BUCKET}" --project="${PROJECT}" \
    --location=US --uniform-bucket-level-access --public-access-prevention

# --- deploy identity: write this bucket + invalidate the CDN, nothing else --
exists gcloud iam service-accounts describe "${DEPLOYER_EMAIL}" --project="${PROJECT}" ||
  gcloud iam service-accounts create "${DEPLOYER}" --project="${PROJECT}" \
    --display-name="rachitlohani.com site deployer"
gcloud storage buckets add-iam-policy-binding "gs://${BUCKET}" --project="${PROJECT}" \
  --member="serviceAccount:${DEPLOYER_EMAIL}" --role=roles/storage.objectAdmin >/dev/null
# rsync also needs storage.buckets.get, which objectAdmin lacks.
gcloud storage buckets add-iam-policy-binding "gs://${BUCKET}" --project="${PROJECT}" \
  --member="serviceAccount:${DEPLOYER_EMAIL}" --role=roles/storage.legacyBucketWriter >/dev/null
gcloud storage buckets add-iam-policy-binding "gs://${SRC_BUCKET}" --project="${PROJECT}" \
  --member="serviceAccount:${DEPLOYER_EMAIL}" --role=roles/storage.objectAdmin >/dev/null
gcloud projects add-iam-policy-binding "${PROJECT}" \
  --member="serviceAccount:${DEPLOYER_EMAIL}" --role=roles/logging.logWriter --condition=None >/dev/null
exists gcloud iam roles describe cdnInvalidator --project="${PROJECT}" ||
  gcloud iam roles create cdnInvalidator --project="${PROJECT}" \
    --title="CDN cache invalidator" --permissions=compute.urlMaps.invalidateCache --quiet
gcloud projects add-iam-policy-binding "${PROJECT}" \
  --member="serviceAccount:${DEPLOYER_EMAIL}" \
  --role="projects/${PROJECT}/roles/cdnInvalidator" --condition=None >/dev/null

# --- backend bucket on the shared load balancer ------------------------------
exists gcloud compute backend-buckets describe "${BACKEND}" --project="${PROJECT}" ||
  gcloud compute backend-buckets create "${BACKEND}" --project="${PROJECT}" \
    --gcs-bucket-name="${BUCKET}" --enable-cdn --cache-mode=CACHE_ALL_STATIC
gcloud storage buckets add-iam-policy-binding "gs://${BUCKET}" --project="${PROJECT}" \
  --member="serviceAccount:${HTTPS_LB_SA}" --role=roles/storage.objectViewer >/dev/null

# --- certificate, added alongside the existing deck certificate --------------
exists gcloud compute ssl-certificates describe "${CERT}" --project="${PROJECT}" ||
  gcloud compute ssl-certificates create "${CERT}" --project="${PROJECT}" \
    --domains="${APEX},${WWW}"
CURRENT_CERTS="$(gcloud compute target-https-proxies describe "${HTTPS_PROXY}" \
  --project="${PROJECT}" --format='value[delimiter=","](sslCertificates.basename())')"
case ",${CURRENT_CERTS}," in
  *",${CERT},"*) echo "Certificate ${CERT} already attached." ;;
  *) gcloud compute target-https-proxies update "${HTTPS_PROXY}" --project="${PROJECT}" \
       --ssl-certificates="${CURRENT_CERTS},${CERT}" ;;
esac

# --- host rules: route this domain to the new bucket, leave deck untouched ---
if ! gcloud compute url-maps describe "${URL_MAP}" --project="${PROJECT}" \
     --format='value(pathMatchers.name)' | grep -q rachitlohani-site; then
  gcloud compute url-maps add-path-matcher "${URL_MAP}" --project="${PROJECT}" \
    --path-matcher-name=rachitlohani-site --default-backend-bucket="${BACKEND}" \
    --new-hosts="${APEX},${WWW}"
fi

# --- plain http -> https (port 80 on the same IP; forwarding rules 2-5 are not billed separately) ---
REDIRECT_MAP="rachitlohani-site-http-redirect"
exists gcloud compute url-maps describe "${REDIRECT_MAP}" --project="${PROJECT}" ||
  gcloud compute url-maps import "${REDIRECT_MAP}" --project="${PROJECT}" --global --quiet \
    --source=<(printf 'name: %s\ndefaultUrlRedirect:\n  httpsRedirect: true\n  redirectResponseCode: MOVED_PERMANENTLY_DEFAULT\n' "${REDIRECT_MAP}")
exists gcloud compute target-http-proxies describe "${REDIRECT_MAP}-proxy" --project="${PROJECT}" ||
  gcloud compute target-http-proxies create "${REDIRECT_MAP}-proxy" --project="${PROJECT}" \
    --url-map="${REDIRECT_MAP}"
exists gcloud compute forwarding-rules describe "${REDIRECT_MAP}-rule" --project="${PROJECT}" --global ||
  gcloud compute forwarding-rules create "${REDIRECT_MAP}-rule" --project="${PROJECT}" --global \
    --load-balancing-scheme=EXTERNAL --network-tier=PREMIUM --address="${ADDRESS}" \
    --target-http-proxy="${REDIRECT_MAP}-proxy" --ports=80

IP="$(gcloud compute addresses describe "${ADDRESS}" --project="${PROJECT}" --global --format='value(address)')"
cat <<MSG

Infrastructure ready. Bucket: gs://${BUCKET}   Deployer: ${DEPLOYER_EMAIL}

Next:
  1. ./infra/gcp/trigger.sh        (creates the merge-to-main deploy trigger)
  2. Deploy once and verify before touching DNS:
       curl -sI --resolve ${APEX}:443:${IP} -k https://${APEX}/
  3. Set DNS (the certificate only issues after these resolve to the load balancer):
       ${APEX}.      A      ${IP}
       ${WWW}.  A      ${IP}
MSG
