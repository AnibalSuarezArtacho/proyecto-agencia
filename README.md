# Alojamiento web para una agencia

Proyecto de clase (2º DAW): servidor de hosting con DNS, LDAP, FTPS y Apache,
y un script que da de alta a un cliente completo con un solo comando.

Dominio: `agenciasuarez.lan` · Red: `192.168.77.0/24` · Servidor: `192.168.77.10`
Entorno: WSL2, Ubuntu 24.04 (distro `agencia-srv`). El "cliente" se simula con un
namespace de red (`ip netns`) conectado al puente `br-agencia`.

## Estructura

| Carpeta | Contenido |
|---|---|
| `dns/` | Configuración de BIND y zonas directa e inversa |
| `ldap/` | Estructura base, ACL, cuenta de servicio y plantilla de cliente |
| `proftpd/` | FTPS con mod_tls y usuarios de LDAP (mod_ldap) |
| `apache/` | Plantilla de virtual host por cliente |
| `scripts/` | `red-lab.sh`, `alta-cliente.sh`, `baja-cliente.sh` |
| `docs/` | Notas y documentación |

## Uso

    sudo ./scripts/red-lab.sh                 # recrea la red del laboratorio (tras reiniciar WSL)
    sudo ./scripts/alta-cliente.sh <cliente>  # alta completa: LDAP, carpeta, DNS y Apache
    sudo ./scripts/baja-cliente.sh <cliente>  # baja con copia previa de la carpeta

Cada cliente queda en `<cliente>.agenciasuarez.lan` y sube su web por FTPS
(`ftp.agenciasuarez.lan`, FTP con TLS obligatorio y cada cliente enjaulado en su carpeta).
La contraseña se genera al azar y se muestra una sola vez al dar de alta.

## Seguridad

- No hay contraseñas reales ni claves privadas en el repositorio.
- `proftpd/ldap-bind.conf.plantilla` lleva una contraseña ficticia; el fichero real
  se genera en el servidor y no se versiona.
- El certificado TLS es autofirmado y su clave privada solo existe en el servidor.
