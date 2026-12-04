# Configuración de GitHub Actions para el fork (`samuelrubiodev/scion`)

Debido a que el token del servidor MCP de GitHub no dispone del permiso `workflow` (`403 Forbidden` al intentar modificar `.github/workflows/*.yml`), los cambios propuestos para los workflows se documentan aquí para aplicarlos localmente con Git/Antigravity o desde la interfaz web de GitHub.

## Cambios recomendados sobre `.github/workflows/`

1. **`.github/workflows/ci.yml`**:
   - Añadir `development` a `on.push.branches: [main, development]`.
   - Añadir bloque `concurrency` para cancelar ejecuciones obsoletas:
     ```yaml
     concurrency:
       group: ci-${{ github.workflow }}-${{ github.ref }}
       cancel-in-progress: true
     ```
   - Instalar `zip` en el paso `Install packages`.
   - En `Reuse the Metal and Swift libraries of the latest release`, añadir fallback a `inigo99/scion` cuando el fork no tenga releases propias:
     ```bash
     if ! gh release download --repo "$GITHUB_REPOSITORY" --pattern '*windows-x64.zip' --dir /tmp/release 2>/dev/null; then
       gh release download --repo "inigo99/scion" --pattern '*windows-x64.zip' --dir /tmp/release 2>/dev/null || true
     fi
     ```
   - Añadir empaquetado ZIP de Windows identificado por commit (`scion-<short_sha>-windows-x64.zip`) y subirlo como artefacto `scion-windows-x64-<short_sha>`.
   - Reducir `retention-days` de `scion-build` (`build.tar`) a `1` día para ahorrar almacenamiento.

2. **`.github/workflows/swift.yml`**:
   - Añadir `development` a `on.push.branches: [main, development]`.
   - Añadir bloque `concurrency` con `cancel-in-progress: true`.

3. **`.github/workflows/heavy.yml`**:
   - Añadir bloque `concurrency` con `cancel-in-progress: true`.
