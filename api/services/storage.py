"""
OBJECT STORAGE (uploaded supplier PDFs)

One place that decides where uploaded documents live:

- AWS S3 (production): set S3_BUCKET_NAME. No keys needed on EC2 —
  boto3 picks up the instance's IAM role automatically.
- MinIO (local development): leave S3_BUCKET_NAME unset and set
  MINIO_ENDPOINT / MINIO_ACCESS_KEY / MINIO_SECRET_KEY / MINIO_BUCKET_NAME
  (same variables and defaults the project always used).
"""

import os

import boto3
from botocore.client import Config
from dotenv import load_dotenv

load_dotenv()


def using_aws_s3() -> bool:
    """True when documents are stored in a real AWS S3 bucket."""
    return bool(os.getenv("S3_BUCKET_NAME"))


def get_bucket_name() -> str:
    if using_aws_s3():
        return os.environ["S3_BUCKET_NAME"]
    return os.getenv("MINIO_BUCKET_NAME", "supplier-documents")


def get_s3_client():
    """Return a boto3 S3 client for AWS S3 or MinIO."""
    if using_aws_s3():
        region = os.getenv("AWS_REGION") or os.getenv("AWS_DEFAULT_REGION") or "ap-south-1"
        return boto3.client(
            "s3",
            region_name=region,
            config=Config(signature_version="s3v4"),
        )

    endpoint = os.getenv("MINIO_ENDPOINT", "http://localhost:9000")
    if not endpoint.startswith(("http://", "https://")):
        endpoint = f"http://{endpoint}"

    return boto3.client(
        "s3",
        endpoint_url=endpoint,
        aws_access_key_id=os.getenv("MINIO_ACCESS_KEY", "minioadmin"),
        aws_secret_access_key=os.getenv("MINIO_SECRET_KEY", "minioadmin123"),
        region_name="us-east-1",
        config=Config(signature_version="s3v4"),
    )


def ensure_bucket(s3_client, bucket_name: str) -> None:
    """
    Create the bucket if it is missing (MinIO only).

    On AWS the bucket is created once by deploy/aws_setup.sh, and the EC2
    role is deliberately not allowed to list or create buckets.
    """
    if using_aws_s3():
        return
    existing = [b["Name"] for b in s3_client.list_buckets().get("Buckets", [])]
    if bucket_name not in existing:
        s3_client.create_bucket(Bucket=bucket_name)
