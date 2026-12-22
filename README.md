# Pi Smart Fan & Power Button

Armé este proyecto porque al configurar mi Raspberry Pi 4 como servidor 24/7 me topé con dos detalles prácticos de los kits básicos: el ventilador de 2 pines permanece encendido todo el tiempo (incluso tras apagar el sistema) y no hay un botón físico para prender o apagar la placa sin desconectar el cable USB-C.

La solución es un módulo compacto que encaja directo sobre 6 pines del GPIO (conector 2×3) para automatizar cualquier ventilador estándar de 5V según la temperatura y añadir un botón de encendido/apagado seguro, aprovechando los overlays nativos del kernel de Linux (`gpio-fan` y `gpio-shutdown`).

## Compatibilidad

Está diseñado principalmente para **Raspberry Pi 3, Raspberry Pi 4 y Zero 2 W**, modelos que no incorporan botón de encendido ni control de ventilador de serie.

> **Nota si tienes una Raspberry Pi 5:** Aunque el circuito y el software funcionan en la Pi 5 si deseas reutilizar un ventilador genérico de 2 pines en el header GPIO, ten en cuenta que ese modelo ya incluye de fábrica un botón de encendido soldado en la placa y un conector PWM dedicado de 4 pines para su disipador oficial.

## Qué incluye el software

* **Control automático por temperatura (`gpio-fan`):** Enciende el ventilador al alcanzar el umbral elegido (50, 55, 60 o 65 °C) y lo apaga solo cuando baja 10 °C.
* **Botón Power seguro (`gpio-shutdown`):** Con una pulsación apaga el sistema limpiamente (deteniendo también el ventilador) y con otra pulsación vuelve a encender la Raspberry Pi sin desenchufar la fuente.
* **Menú en terminal (`smartfan`):** Interfaz en consola para probar el ventilador durante 5 segundos, cambiar la temperatura de activación, revisar el historial de ciclos o desinstalar todo.
* **Monitor en vivo (`temp`):** Muestra la temperatura actual, el estado del ventilador y el tiempo acumulado en ese estado usando `/proc/uptime` (inmune a cambios de hora al arrancar sin red). El historial se registra en `/var/log/fan_cycles.log` con rotación automática (`logrotate`) para cuidar la microSD.

## Materiales para armar el módulo (placa de 5×7 huecos)

Si deseas armarlo en baquelita perforada o probarlo primero en protoboard:

* 1 transistor NPN: `KN2222`, `2N2222A` o `PN2222` (encapsulado TO-92)
* 1 resistencia de `330 Ω` (naranja, naranja, marrón)
* 1 diodo rectificador `1N4004` o `1N4007` (protección contra picos inversos del motor)
* 1 pulsador táctil de 2 pines
* 1 conector hembra `2×3` (paso 2.54 mm, para los pines 3 al 8 de la Raspberry Pi)
* 1 conector macho `1×2` (paso 2.54 mm, para conectar el ventilador de 5V)

### Conexión de pines

*(Nota: Pronto agregaré fotos reales del montaje en baquelita y protoboard para ilustrar paso a paso cada soldadura).*

| Pin Raspberry Pi | Función | Conexión en el módulo |
| :--- | :--- | :--- |
| **Pin 4** (`+5V`) | Alimentación | Cable rojo (`+`) del ventilador y cátodo (franja plateada) del diodo `1N4004`. |
| **Pin 5** (`GPIO 3`) | Botón Power | Una pata del pulsador. |
| **Pin 6** (`GND`) | Tierra | Emisor (`E`) del transistor `KN2222` y la otra pata del pulsador. |
| **Pin 8** (`GPIO 14`) | Señal ventilador | A través de la resistencia de `330 Ω` hacia la Base (`B`) del `KN2222`. |
| *(Interno)* | Negativo conmutado | Colector (`C`) del `KN2222` al cable negro (`-`) del ventilador y ánodo del diodo. |

## Instalación

Probado en **Ubuntu Server** y **Raspberry Pi OS** (compatible también con DietPi y Kali Linux). Ejecuta en tu terminal:

```bash
curl -sSL https://raw.githubusercontent.com/lucdev/pi-smart-fan/refs/heads/main/install.sh -o install.sh && sudo bash install.sh
```

Si estás armando el circuito en protoboard y conectaste la señal del ventilador a otro pin (por ejemplo, **GPIO 17 / Pin físico 11**), ejecuta el comando indicando el número de pin BCM al final:

```bash
curl -sSL https://raw.githubusercontent.com/lucdev/pi-smart-fan/refs/heads/main/install.sh -o install.sh && sudo bash install.sh 17
```

Tras reiniciar, tendrás disponibles dos comandos:

* `smartfan` — Abre el panel de configuración, prueba de 5 segundos, historial y desinstalación.
* `temp` — Abre directamente el monitor térmico en tiempo real.

## Solución rápida de problemas

* **El ventilador intenta girar pero se frena:** Verifica que la resistencia sea de `330 Ω` (o `220 Ω`); resistencias mayores como `1 kΩ` limitan demasiado la corriente de base a 3.3V. Revisa también la orientación de las patas del transistor (`E - B - C` mirando la cara plana).
* **El ventilador gira 2 segundos al encender la Raspberry Pi:** Es normal al usar el **Pin 8 (`GPIO 14`)** porque corresponde al puerto serial (UART) durante el arranque; en cuanto carga el sistema, se detiene hasta alcanzar la temperatura configurada.

## Licencia

Distribuido bajo licencia **MIT**. Consulta el archivo [LICENSE](LICENSE) para más detalles.
