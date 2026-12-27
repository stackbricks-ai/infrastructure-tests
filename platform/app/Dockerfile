FROM python:3.13-alpine
RUN pip install --no-cache-dir "psycopg[binary]==3.2.*"
COPY shop.py /shop.py
ARG VERSION
ENV VERSION=$VERSION
USER 10001
ENTRYPOINT ["python", "-u", "/shop.py"]
