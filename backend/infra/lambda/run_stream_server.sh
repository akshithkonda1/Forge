#!/bin/sh
# Lambda handler for the streaming function. With AWS_LAMBDA_EXEC_WRAPPER set
# to /opt/bootstrap, the Lambda Web Adapter layer starts this script and relays
# HTTP to the server it launches.
exec python3 stream_server.py
