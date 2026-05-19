#!/bin/sh

 # Set the following environment variables to match your environment and needs
export PGUSER=$USER
export PGPASSWORD=$Password
export PGPORT=$PORT
export AWS_ACCOUNT_ID=$ACCOUNT_ID
export EM_ROLE=rds-monitoring-role
 
 # PI Keys are per region so this is a bit messy, if you add regions here there is a case statement below which needs updating
export USW2_PI_KEY="$PI_KEY"
export USE1_PI_KEY=""
export USE2_PI_KEY=""
export EUW1_PI_KEY=""
export EUW2_PI_KEY=""
export APSE1_PI_KEY=""
export APSE2_PI_KEY=""
