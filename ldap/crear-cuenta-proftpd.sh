#!/bin/bash
# Crea la cuenta de servicio cn=proftpd con una contraseña aleatoria.
# La contraseña se guarda solo en /root/proftpd-ldap.pass (permisos 600), nunca en el repositorio.
set -e
[ "$EUID" -eq 0 ] || { echo "Ejecuta con sudo"; exit 1; }
PASS=$(openssl rand -base64 18)
HASH=$(slappasswd -s "$PASS")
ldapadd -Q -Y EXTERNAL -H ldapi:/// <<LDIF
dn: cn=proftpd,ou=servicios,dc=agenciasuarez,dc=lan
objectClass: organizationalRole
objectClass: simpleSecurityObject
cn: proftpd
description: Cuenta de servicio de ProFTPD
userPassword: $HASH
LDIF
umask 077
printf %s "$PASS" > /root/proftpd-ldap.pass
echo "Cuenta creada; contraseña guardada en /root/proftpd-ldap.pass"
