# Deploying to AWS

Everything runs from the AWS console in your browser. You don't need anything installed on your laptop.

| Piece | Where it runs |
|---|---|
| React frontend | S3 static website |
| FastAPI + 5 agents | EC2 `m7i-flex.large` (Docker) |
| PostgreSQL, Redis, Qdrant | Same EC2, Docker Compose |
| Uploaded supplier PDFs | Private S3 bucket |

**What you need:** an AWS account and an AI key with credit, either OpenAI (`sk-...`) or OpenRouter (`sk-or-...`). The script detects which one you paste. A Resend key (emails) and a NewsAPI key (live news) are optional.

**Time:** about 20 minutes, mostly waiting for the first build.

---

## Step 1: Create the AWS resources (CloudShell)

1. Sign in to the AWS console.
2. Your project's Region is fixed by AWS. New "projects" accounts are locked to one home Region based on your contact country (for example, UAE uses **Europe (Stockholm) eu-north-1**). You can check it in AWS Settings → Projects. The script uses `eu-north-1` by default; pass `REGION=...` if yours is different.
3. Click the **CloudShell** icon (the `>_` square, top bar, left of the bell). Wait for the terminal to open.
4. Paste this and press Enter:

   ```bash
   curl -fsSL https://raw.githubusercontent.com/mohamedsahadm786/agentic_supplier_risk_ai/aws-redeploy/deploy/aws_setup.sh -o aws_setup.sh && bash aws_setup.sh
   ```

5. Read the summary it prints and type `y`.

The script creates two S3 buckets, an IAM role, a security group, an Elastic IP and the EC2 instance. At the end it prints your **website URL** and **API URL**. Keep them.

If it stops with a message about "Block Public Access for this account", follow the instructions it prints, then run `bash aws_setup.sh` again. Re-running is safe; anything that already exists is reused.

## Step 2: Wait about 3 minutes

The new server installs Docker and downloads the code on first boot.

## Step 3: Connect to the server

1. Open the **EC2** console, then **Instances**.
2. Tick **supplier-risk-api** and click **Connect** (top right).
3. On the **EC2 Instance Connect** tab, click **Connect**. A terminal opens in a new browser tab.
   *(If that fails, use the **Session Manager** tab instead.)*

## Step 4: Deploy the app

In that server terminal, run:

```bash
sudo bash /opt/agentic_supplier_risk_ai/deploy/server_deploy.sh
```

It will ask for:

- **AI key** (OpenAI or OpenRouter). Paste it. Nothing shows while you paste; that's normal. It checks the key straight away.
- **Resend key, NewsAPI key.** Optional; press Enter to skip.
- **Admin email and password.** This becomes your `super_admin` login for `/platform-admin`.

Then it builds and starts everything, loads the RAG knowledge base, builds the website and uploads it to S3. The first run takes about 10 minutes. It finishes by printing your links.

## Step 5: Check it

1. Open the **website URL**. The landing page should load.
2. **Sign up** with a new company. You become that company's admin.
3. Add a supplier, upload a PDF, start an evaluation. It takes a few minutes.
4. To watch the agents work, run this in the server terminal:
   `cd /opt/agentic_supplier_risk_ai && sudo docker compose logs -f api`
5. Log in with your admin email to see `/platform-admin`.

---

## Everyday commands (on the server)

```bash
cd /opt/agentic_supplier_risk_ai
sudo docker compose ps                                  # status
sudo docker compose logs -f api                         # live API logs
sudo docker compose restart api                         # restart the API
sudo git pull && sudo bash deploy/server_deploy.sh      # deploy new code
sudo bash deploy/server_deploy.sh --frontend-only       # re-upload the website
sudo rm .env && sudo bash deploy/server_deploy.sh       # re-enter API keys
```

> If you re-enter keys with `rm .env`, new database and Redis passwords are generated too. Delete the old data first so they match: `sudo docker compose down -v` (this wipes the database).

## Saving credits

The EC2 instance costs roughly **$0.10/hour** (about $70/month if left on), paid from your free-plan credits.

- **Pause:** EC2 console → select the instance → **Instance state → Stop**. Data is kept. The Elastic IP stays, so the website keeps working after you **Start** it again. The app restarts by itself.
- **Delete everything:** in CloudShell:

  ```bash
  curl -fsSL https://raw.githubusercontent.com/mohamedsahadm786/agentic_supplier_risk_ai/aws-redeploy/deploy/aws_teardown.sh -o aws_teardown.sh && bash aws_teardown.sh
  ```

## Troubleshooting

| Symptom | Fix |
|---|---|
| `First-boot setup hasn't finished yet` | Wait a minute. Progress: `sudo tail -f /var/log/supplier-risk-bootstrap.log` |
| Website loads but login/signup fails | Check the API: open `http://<API IP>:8000/health`. Check that `CORS_ORIGINS` in `.env` matches the website URL exactly. |
| Evaluation ends as "failed" | `sudo docker compose logs api`. Usually an OpenAI key or credit problem. |
| No completion email | Resend's test sender `onboarding@resend.dev` only delivers to your own Resend account email. Verify a domain in Resend to email anyone. |

## Notes

- The site and API use plain HTTP, as in the original deployment. For HTTPS you would put CloudFront in front of S3 and a domain plus certificate in front of the API.
- MinIO was replaced by S3. Its free Docker images stopped being published in October 2025, so `minio/minio` no longer downloads.
