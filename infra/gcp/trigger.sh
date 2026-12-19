#!/usr/bin/env bash
# Creates the Cloud Build trigger that deploys the site on every push to main
# (i.e. whenever a PR is merged). Run after provision.sh.
#
# Prerequisite: a Developer Connect connection (github-rachitlohani) authorised for this repo.
# existing connection in qubere-demo was authorised for the `qubere` GitHub org;
# for this personal repo the Google Cloud GitHub app must also be installed on
# Rachitlohani/rachitlohani.com (GitHub > Settings > Applications). If the link
# step below fails, that is why.
set -euo pipefail

PROJECT="${GCP_PROJECT_ID:-qubere-demo}"
REGION="${GCP_REGION:-us-west1}"
CONNECTION="${DEV_CONNECT_CONNECTION:-github-rachitlohani}"
REPO_URI="${SITE_REPO_URI:-https://github.com/Rachitlohani/rachitlohani.com.git}"
LINK="rachitlohani-com"
BUCKET="${SITE_BUCKET:-${PROJECT}-rachitlohani-site}"
TRIGGER="rachitlohani-site-deploy"
SA="projects/${PROJECT}/serviceAccounts/rachitlohani-site-deployer@${PROJECT}.iam.gserviceaccount.com"

if ! gcloud developer-connect connections git-repository-links describe "${LINK}" \
     --connection="${CONNECTION}" --location="${REGION}" --project="${PROJECT}" >/dev/null 2>&1; then
  gcloud developer-connect connections git-repository-links create "${LINK}" \
    --connection="${CONNECTION}" --location="${REGION}" --project="${PROJECT}" \
    --clone-uri="${REPO_URI}"
fi

# The deploy account must be able to read the repo through Developer Connect.
gcloud projects add-iam-policy-binding "${PROJECT}" \
  --member="serviceAccount:${SA#projects/${PROJECT}/serviceAccounts/}" \
  --role=roles/developerconnect.readTokenAccessor --condition=None >/dev/null

if gcloud builds triggers describe "${TRIGGER}" --region="${REGION}" --project="${PROJECT}" >/dev/null 2>&1; then
  echo "Trigger ${TRIGGER} already exists."
else
  gcloud alpha builds triggers create developer-connect \
    --project="${PROJECT}" --region="${REGION}" --name="${TRIGGER}" \
    --git-repository-link="projects/${PROJECT}/locations/${REGION}/connections/${CONNECTION}/gitRepositoryLinks/${LINK}" \
    --branch-pattern='^main$' \
    --build-config="cloudbuild.yaml" \
    --substitutions="_SITE_BUCKET=${BUCKET}" \
    --service-account="${SA}"
fi
echo "Trigger ${TRIGGER} ready: every push to main builds and publishes gs://${BUCKET}."
