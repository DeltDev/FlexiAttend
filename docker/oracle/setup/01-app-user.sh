#!/bin/bash
# The 26ai Free Lite image has no APP_USER option, and its FREEPDB1 has no
# USERS tablespace, so this script does both jobs on the first start:
#   1. create a small tablespace for the application,
#   2. create the application user in FREEPDB1 with a quota on it.
# It is mounted at /opt/oracle/scripts/startup, which runs after every database
# start, so it checks first and does nothing when the user already exists.
# User name and password come from the container environment (DB_USER,
# DB_PASSWORD), so no secret is committed to the repository.
set -euo pipefail

: "${DB_USER:?DB_USER is not set}"
: "${DB_PASSWORD:?DB_PASSWORD is not set}"
: "${DB_APP_TABLESPACE:=DEXA_DATA}"
# FREEPDB1 has db_create_file_dest empty, so the datafile needs a full path.
: "${DB_DATA_DIR:=/opt/oracle/oradata/FREE/FREEPDB1}"
TS_LC=$(printf '%s' "${DB_APP_TABLESPACE}" | tr 'A-Z' 'a-z')

exists=$(sqlplus -s / as sysdba <<SQL | grep -oE '[0-9]+' | tail -1
set heading off feedback off pagesize 0 echo off verify off
alter session set container = FREEPDB1;
select count(*) from dba_users where username = upper('${DB_USER}');
SQL
)

if [ "${exists}" = "1" ]; then
  echo "app user ${DB_USER} already exists in FREEPDB1"
  exit 0
fi

sqlplus -s / as sysdba <<SQL
whenever sqlerror exit failure
alter session set container = FREEPDB1;
create tablespace ${DB_APP_TABLESPACE}
  datafile '${DB_DATA_DIR}/${TS_LC}01.dbf'
  size 200M autoextend on next 50M maxsize 2G;
create user ${DB_USER} identified by "${DB_PASSWORD}"
  default tablespace ${DB_APP_TABLESPACE} quota unlimited on ${DB_APP_TABLESPACE};
grant connect, resource, create session, create table, create sequence,
      create view, create trigger, create procedure, create synonym to ${DB_USER};
SQL

echo "app user ${DB_USER} created in FREEPDB1 on tablespace ${DB_APP_TABLESPACE}"
