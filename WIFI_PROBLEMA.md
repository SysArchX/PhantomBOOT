# Por que o Wi-Fi cai após ~1 minuto no PhantomBOOT (Debian Phosh no Galaxy A17)

Data: 31 de dezembro de 2026  
Dispositivo: Galaxy A17 (SM-A175F), Android 16, SDK 36, hardware mt6789, chip Wi-Fi MediaTek MT6631  
Versão atual do app: v2.0.46

---

## 1. Resumo do problema

O Wi-Fi conecta normalmente ao bootar o Debian Phosh. Após aproximadamente 1 minuto, a conexão cai. O NetworkManager tenta reconectar, mas cai de novo. O ciclo se repete indefinidamente. O usuário precisa reiniciar o serviço ou o boot para ter Wi-Fi novamente.

O usuário não quer "gambiarras" (loops de keepalive, fd aberto, apt install em segundo plano). Quer que o Wi-Fi funcione de forma contínua e estável.

---

## 2. O que acontece passo a passo (segundo os logs)

### 2.1 Boot

O firmware do chip Wi-Fi MediaTek (MT6631) liga o "power management" por padrão. Isso aparece no log do kernel:

```
mtk_cfg80211_set_power_mgmt: enabled=1, timeout=-1, fgTIMPresend=0
```

"Power management" (gerenciamento de energia) significa: o chip entra em modo de economia de energia (dorme) quando não tem tráfego de rede. Isso é feito para economizar bateria no celular.

### 2.2 Conexão

O NetworkManager conecta ao roteador normalmente. O log mostra:

```
Wi-Fi conectado automaticamente pelo NetworkManager
Wi-Fi conectado: GENERAL.CONNECTION:wifi_3
Wi-Fi conectado com sucesso
```

O Wi-Fi funciona. O usuário pode navegar, etc.

### 2.3 ~1 minuto depois: a queda

O chip entra em modo de economia de energia (dorme). Como está dormindo, ele não responde às mensagens do roteador. O log mostra:

```
ACK fail:7
WLAN timeout: active_count(13), active_time(31), total_time(2805)
DisconnectReason=8
```

- **ACK fail** = o roteador enviou pacotes mas o chip não confirmou recebimento (porque estava dormindo).
- **WLAN timeout** = o firmware detectou que o chip ficou inativo por muito tempo.
- **DisconnectReason=8** = o roteador derrubou a conexão porque o chip parou de responder.

### 2.4 Tentativas de reconexão

O NetworkManager detecta a queda e tenta reconectar. O log mostra múltiplos ciclos:

```
GENERAL.STATE: 50 (connecting (configuring))
GENERAL.CONNECTION: wifi_2
```

Mas como o power management continua ligado, o chip dorme de novo e a conexão cai outra vez. O ciclo se repete.

---

## 3. Por que as tentativas anteriores não funcionaram

### 3.1 `iw power_save off`

**O que faz:** desliga o power save no momento da execução, via comando `iw dev wlan0 set power_save off`.

**Por que não resolveu sozinho:** o NetworkManager, ao reconectar, **reativa** o power save porque o perfil da rede tinha `wifi.powersave=2`. O valor 2 significa "LIGAR power save". Então o NM sobrescrevia o `iw power_save off` a cada reconexão.

### 3.2 `SETSUSPENDMODE 0`

**O que faz:** envia o comando `SETSUSPENDMODE 0` para o driver do firmware MediaTek. Isso desliga a suspensão no nível do driver/firmware.

**Por que não resolveu sozinho:** o firmware ainda pode reativar o power management por causa do perfil do NM (`wifi.powersave=2`). O comando SETSUSPENDMODE é enviado, mas o NM reativa o power save na reconexão.

### 3.3 `wpa_cli power_save off`

**O que faz:** tenta desligar o power save via wpa_supplicant.

**Por que não funcionou:** o driver MediaTek não suporta esse comando via wpa_cli. O log mostra `FAIL` repetidamente:
```
power_save off em wlan0 via wpa_cli: FAIL
```

### 3.4 Loops de keepalive (ping a cada 10s)

**O que faz:** envia ping ao gateway a cada 10 segundos para manter o chip ativo (não dormir).

**Por que não resolveu a causa:** o keepalive mascara o problema (mantém o chip acordado enquanto o ping funciona), mas não desliga o power management. Se o ping falhar por qualquer motivo, o chip dorme e a conexão cai. Além disso, o usuário não quer loops/gambiarras.

### 3.5 fd do wmtWifi mantido aberto

**O que faz:** mantém um file descriptor aberto em `/dev/wmtWifi` para impedir que o firmware desligue o Wi-Fi.

**Por que não resolveu a causa:** é uma gambiarra (hack). Mantém o hardware "acordado" artificialmente, mas não corrige a configuração de power management. O usuário não quer isso.

### 3.6 `ensureIw` (instalar iw via apt)

**O que faz:** instala o pacote `iw` via apt em segundo plano após a primeira conexão.

**Por que não resolveu a causa:** é uma gambiarra. O `iw` estático (v6.9) já vem embutido no APK e é copiado para o chroot antes do boot. Instalar via apt é desnecessário e pode falhar (como mostrou o log: "iw real ausente apos tentativas de instalar").

### 3.7 Zygote ativo (padrão antigo)

**O que faz:** mantém o zygote do Android ativo, que mantém os serviços Wi-Fi do Android rodando.

**Por que causava problema:** os serviços Wi-Fi do Android (wificond, HALs) podem reativar o power management do chip, sobrescrevendo as configurações feitas no Debian. Parar o zygote remove esses serviços.

---

## 4. A causa raiz identificada

Os perfis do NetworkManager tinham `wifi.powersave=2`. O valor 2 significa "LIGAR power save" (enable). Após cada conexão, o NM reaplicava essa configuração, sobrescrevendo o `iw power_save off`. O chip voltava a entrar em modo de economia de energia e a conexão caía após ~1 minuto.

A tabela de valores do `wifi.powersave` no NetworkManager:
- 0 = padrão (default)
- 1 = desligar (disable) ← CORRETO
- 2 = ligar (enable) ← ESTAVA ASSIM (ERRADO)
- 3 = ignorar (ignore)

---

## 5. A correção aplicada (v2.0.46)

Troquei `wifi.powersave=2` para `wifi.powersave=1` (desligar) em:

1. **Arquivo de configuração global do NM** (`/etc/NetworkManager/conf.d/99-phoshdualboot.conf`):
   ```
   wifi.powersave=1
   ```

2. **Arquivo de correção MediaTek** (`/etc/NetworkManager/conf.d/99-mediatek-fix.conf`):
   ```
   wifi.powersave=1
   ```

3. **Template de perfil gerado** para cada rede Wi-Fi (no bloco `[wifi]` do `.nmconnection`):
   ```
   powersave=1
   ```

4. **Comando `nmcli connection modify`** que ajusta perfis existentes no boot:
   ```
   nmcli connection modify "$_wcn" 802-11-wireless.powersave 1
   ```

Além disso:
- Zygote parado por padrão (`PHOSH_STOP_ZYGOTE=1`) — remove serviços Wi-Fi do Android.
- Sem loop keepalive, sem fd do wmtWifi aberto, sem apt ensureIw.
- `iw` estático v6.9 embutido no APK, copiado para o chroot antes do boot.

---

## 6. Por que ainda pode não ter funcionado (v2.0.46)

Se o Wi-Fi ainda cai após instalar a v2.0.46, as possíveis causas são:

### 6.1 Power management do firmware MediaTek

O `mtk_cfg80211_set_power_mgmt: enabled=1` é definido pelo firmware no init, **antes** de qualquer comando do NM ou `iw`. Mesmo com `wifi.powersave=1` no NM, o firmware pode reativar o power management por conta própria. O comando `SETSUSPENDMODE 0` é enviado, mas pode não ser suficiente para esse firmware específico.

**Como verificar:** nos logs novos, procurar por `mtk_cfg80211_set_power_mgmt` após a conexão. Se aparecer `enabled=1` de novo, o firmware está reativando.

### 6.2 Perfil NM não sendo aplicado

Se o `nmcli connection modify` falhar (por erro de sintaxe, permissão, ou o perfil não existir), o `wifi.powersave` não é alterado. O script usa `2>/dev/null || true`, então falhas são silenciosas.

**Como verificar:** nos logs novos, procurar por erros do `nmcli` ou verificar manualmente com `nmcli connection show <nome> | grep powersave`.

### 6.3 Power management no nível do dispositivo (sysfs)

O dispositivo Wi-Fi (`/sys/devices/platform/soc/18000000.wifi`) tem um arquivo `power/control` que pode estar em `auto` (permitir suspensão). O log inicial mostrou:
```
power/control: on
runtime_status: unsupported
```
Isso pode significar que o runtime PM do kernel está permitindo suspensão.

### 6.4 Thermal (temperatura)

O log mostra o chip verificando temperatura:
```
wmt_dev_tm_temp_query: current_temp = 0x28
```
Se o chip esquentar, o firmware pode desligar o Wi-Fi para proteção térmica.

### 6.5 Roaming

O firmware tem roaming ativado (troca de AP quando o sinal enfraquece). Se o roaming for acionado indevidamente, pode causar desconexão.

---

## 7. O que é necessário para avançar

Preciso dos logs da **v2.0.46** (não da v2.0.44 que você enviou anteriormente). Especificamente:

1. **`boot.log`** — para confirmar:
   - Que o script v2.0.46 rodou (deve aparecer `Wi-Fi conectado com sucesso`).
   - Que **não** aparecem mais: `keepalive`, `wmtWifi: fd mantido`, `instalacao do iw real em segundo plano`, `mantendo zygote ativo`.
   - Se aparece `mtk_cfg80211_set_power_mgmt: enabled=1` após a conexão (indica reativação pelo firmware).

2. **`last_wifi_session.log`** — para ver:
   - O `DisconnectReason` (8 = timeout, 4 = desassociação, etc.).
   - Se `power_save` fica `off` ou volta a `on`.
   - O tempo exato entre conexão e queda.

Com esses logs eu posso determinar se o problema é:
- Firmware reativando power management (precisa de comando adicional).
- NM não aplicando a configuração (erro no script).
- Outra causa (thermal, roaming, interferência).

---

## 8. Histórico de versões relevantes

| Versão | O que fez | Resultado |
|--------|-----------|-----------|
| v2.0.35 | Watchdog de Wi-Fi que reiniciava NM | Removido (derrubava a conexão) |
| v2.0.36 | Removido watchdog | Wi-Fi ainda caía |
| v2.0.38 | Corrigiu sintaxe do script | Wi-Fi ainda caía |
| v2.0.39 | `wpa_cli power_save off` + `nmcli powersave 3` | wpa_cli retornava FAIL |
| v2.0.40 | Keepalive com ping (10s) | Mascarava, não resolvia |
| v2.0.41 | Instalar iw via apt em segundo plano | Falhava ("iw real ausente") |
| v2.0.42 | iw estático embutido no APK | iw disponível, mas power save continuava |
| v2.0.43 | Removido ensureIw (apt), power save agressivo | power save ainda reativado pelo NM |
| v2.0.44 | Loop rápido de power save (5s), fd wmtWifi aberto | Gambiarras, não resolvia causa |
| v2.0.45 | Removidas gambiarras, zygote parado, SETSUSPENDMODE 0 | power save ainda reativado pelo NM (powersave=2) |
| v2.0.46 | `wifi.powersave` 2→1 nos perfis NM | **Pendente validação em campo** |

---

## 9. Comandos úteis para debug manual (no chroot)

Se quiser testar manualmente no Debian Phosh:

```bash
# Verificar power save atual
iw dev wlan0 get power_save

# Desligar power save manualmente
iw dev wlan0 set power_save off

# Verificar configuração do NM
nmcli connection show wifi_3 | grep -i powersave

# Verificar se o firmware reativou
dmesg | grep -i "set_power_mgmt\|SETSUSPENDMODE"

# Verificar estado da interface
ip link show wlan0
iw dev wlan0 link
```

---

## 10. Conclusão

O problema não é de software puro (configuração) nem de hardware (o chip funciona). É a **interação entre o firmware MediaTek (que liga power management por padrão) e o NetworkManager (que reativava power save via `wifi.powersave=2`)**. A correção v2.0.46 remove a reativação pelo NM. Se o firmware ainda reativar por conta própria, será necessário investigar comandos adicionais do driver MediaTek (sysfs, debugfs, ou ioctl direto).

A validação depende dos logs da v2.0.46 em campo.
