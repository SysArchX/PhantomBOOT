# Erros conhecidos (PhantomBOOT)

## Tela / desempenho
- Artefatos e lag na interface.
- Causa provavel: watcher do botao power (v1.1.20) lia TODOS os dispositivos /dev/input, incluindo o touchscreen, com dd/od em cada evento.
- Correcao aplicada (v1.1.21+): watcher filtra apenas dispositivos com KEY_POWER (bit 116).
- Se o lag persistir, verificar governor (performance), WLR_RENDERER (gles2), e se o Phosh nao esta rodando em software.

## Wi-Fi
- Rede nao aparece ou nao conecta.
- Causas provaveis: interface nao e wlan0; NetworkManager ignorando a interface; firmware MediaTek ausente; rfkill bloqueado; wpa_supplicant nao iniciado.
- Correcao aplicada: deteccao dinamica da interface Wi-Fi; config NM para managed=1; rfkill unblock; wpa_supplicant + NM iniciados.

## Audio
- Sem som no alto-falante.
- Causas provaveis: PulseAudio nao iniciou; sink padrao errado; usuario fora do grupo audio; ALSA bloqueado.
- Correcao aplicada: PulseAudio como daemon; usuario no grupo audio; sink padrao definido automaticamente.

## Tela ligar/desligar
- Botao power nao apagava/acendia corretamente.
- Causa: DPMS do Phoc travava ao reativar (especialmente em AMOLED).
- Correcao aplicada: alternancia da saida DSI-1 via wlr-randr (sem suspender).

## USB tethering (teste)
- Conectar o celular ao notebook por USB e compartilhar internet.
- Correcao aplicada: loop DHCP em usb0/usb1/enp0s20u1.

## Teclado
- Teclado virtual basico.
- Sugestao: instalar squeekboard atualizado ou wvkbd; configurar layout e auto-show.

## Versoes afetadas
- v1.1.19: artefatos voltaram (watcher Android de backlight).
- v1.1.20: lag severo por leitura do touchscreen no watcher de power.
- v1.1.21+: correcoes acima.