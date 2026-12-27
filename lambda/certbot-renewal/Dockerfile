FROM public.ecr.aws/lambda/python:3.15-arm64@sha256:9e933b6b4b1fe4bda3e5433a81a4402766c3b3b608fe95fe7a8167fd7363b351

RUN pip install --no-cache-dir certbot certbot-dns-route53 boto3 cryptography

COPY handler.py ${LAMBDA_TASK_ROOT}/

CMD ["handler.handler"]
