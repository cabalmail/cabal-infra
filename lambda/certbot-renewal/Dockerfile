FROM public.ecr.aws/lambda/python:3.15-arm64@sha256:b87539c6d8015e7f6b9c3a43e36c472b41951f4859733c5bc31d534f855e10f1

RUN pip install --no-cache-dir certbot certbot-dns-route53 boto3 cryptography

COPY handler.py ${LAMBDA_TASK_ROOT}/

CMD ["handler.handler"]
