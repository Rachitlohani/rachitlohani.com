# Rachit Lohani — Personal Site

Static, SEO‑first website built with Astro + MDX. Content lives in Git and can be edited with simple Markdown.

## Stack
- Astro 5
- MDX for long‑form writing
- Static hosting friendly

## Project Structure
- `src/pages/` — Route files (Home, About, Insights, Personal, Contact)
- `src/layouts/` — Base layout with SEO metadata
- `src/components/` — Nav, Footer
- `src/content/` — MDX content collections (Insights)
- `src/data/medium.ts` — External blog links (Medium)
- `public/` — Static assets (images, robots.txt)

## Local Development
```bash
npm install
npm run dev
```

## Production Build
```bash
npm run build
npm run preview
```

## Content Editing

### Insights (local posts)
Add MDX files under `src/content/insights/`.

Example frontmatter:
```md
---
title: "My Post"
seoTitle: "Optional SEO Title"
description: "One‑sentence summary"
image: "/images/insights/my-post.jpg"
pubDate: 2026-02-11
tags: ["leadership", "systems"]
draft: false
---

Your content here.
```

### Medium links
Update `src/data/medium.ts`.

```ts
export const mediumPosts = [
  { title: "Title", url: "https://medium.com/...", image: "/images/medium/your-image.svg" }
];
```

## SEO Notes
- Canonical URLs, Open Graph, and Twitter metadata are set in `src/layouts/BaseLayout.astro`.
- Article JSON‑LD is added for each Insight in `src/pages/insights/[slug].astro`.
- Sitemap and robots are enabled via `astro.config.mjs` and `public/robots.txt`.

## Deployment
The site is static and is hosted on Google Cloud Storage behind the shared HTTPS load balancer in the `qubere-demo` GCP project.

- **Deploys:** every merge to `main` runs `cloudbuild.yaml` (via the `rachitlohani-site-deploy` Cloud Build trigger): `npm ci && npm run build`, sync `dist/` to the bucket, invalidate the CDN. It is independent of the Qubere app pipelines.
- **One-time setup:** `infra/gcp/provision.sh` (bucket with `404.html` error page, CDN-enabled backend bucket with Brotli/gzip compression and HSTS, managed certificate, `www` → apex redirect and trailing-slash host rules, http→https redirect, deploy service account), then `infra/gcp/trigger.sh`. Both are idempotent. See the comments at the top of each for prerequisites.
- **DNS cutover:** Because Netlify sends a 1-year HSTS header and classic Google-managed certs only issue after DNS points to `136.68.246.166`, attach a temporary DNS-01 cert to `qubere-sales-deck-https-proxy` alongside `rachitlohani-site-cert` before flipping DNS (and keep existing `MX` and `TXT` records intact). Remove the temporary cert once `rachitlohani-site-cert` is `ACTIVE`.
- **Manual deploy:** `gcloud builds submit . --project=qubere-demo --config=cloudbuild.yaml --substitutions=_SITE_BUCKET=qubere-demo-rachitlohani-site --gcs-source-staging-dir=gs://qubere-demo-rachitlohani-site-build-src/source --service-account=projects/qubere-demo/serviceAccounts/rachitlohani-site-deployer@qubere-demo.iam.gserviceaccount.com` (stages source in a dedicated bucket, not the shared Cloud Build one).

## Troubleshooting
- If `npm install` fails with Astro/MDX peer dependency errors, ensure Astro 5 is installed (see `package.json`).

---
Maintained by Rachit Lohani.
