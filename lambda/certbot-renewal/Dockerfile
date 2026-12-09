FROM public.ecr.aws/lambda/python:3.15-arm64@sha256:28397ac130967e7bacb85cb7cee14a581b63a531b3802fbbe3b8187ff98c8476

RUN pip install --no-cache-dir certbot certbot-dns-route53 boto3 cryptography

COPY handler.py ${LAMBDA_TASK_ROOT}/

CMD ["handler.handler"]
