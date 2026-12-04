FROM public.ecr.aws/lambda/python:3.15-arm64@sha256:37b8f6022de71e3a0484d30fa46fad031ea838106fa126b694e2b4f87e491d6e

RUN pip install --no-cache-dir certbot certbot-dns-route53 boto3 cryptography

COPY handler.py ${LAMBDA_TASK_ROOT}/

CMD ["handler.handler"]
