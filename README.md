# BioCapture

App Android (Flutter) para captura de biometria — digitais e face — e verificação em duas fontes de dados:

- **BioCapture**: API própria ([BioCaptureAPI](../BioCaptureAPI)), busca 1:N contra as pessoas cadastradas.
- **Datavalid** (SERPRO v5): validação 1:1 do titular de um CPF contra a base oficial.

## Fluxos

Na tela inicial o operador escolhe primeiro a **Operação**:

- **Consulta**: escolhe a **Fonte de Dados** (BioCapture ou Datavalid), o **Tipo de Biometria** e, para digitais, o **Método de Captura**. Com Datavalid, o CPF do titular é obrigatório (com validação dos dígitos verificadores).
- **Cadastro**: grava a biometria no BioCapture (`POST /register`), sem escolha de fonte. Pede o **CPF** (validado, enviado só com dígitos como `identifier`) e o **Nome** (opcional). Facial e digitais são cadastrados separadamente, uma captura por envio, contra o mesmo CPF: a API soma as biometrias ao cadastro existente e substitui o dedo recapturado.

| Captura | Como funciona | Envio |
| --- | --- | --- |
| **Digitais por câmera** | Captura touchless com o SDK **Tech5 T5AirSnap** (polegar ou 4 dedos, mão direita/esquerda). O SDK segmenta cada dedo, gera WSQ e calcula o **NFIQ2** do NIST (0–100, maior = melhor), exibido em cada dedo (verde ≥ 60, laranja 35–59, vermelho < 35 — faixas só visuais). O modelo fica em `android/app/src/main/assets/models/finger_nfiq2_cv.txt` + `.yaml` (~53 MB); se não carregar, a captura segue sem NFIQ2. | WSQ de cada dedo |
| **Digitais por leitor USB** | Leitores **Futronic** (WSQ) ou **DigitalPersona U.are.U** (PNG), detectados pelo vendor ID. No Datavalid, o dedo é escolhido na tela inicial. | WSQ ou PNG |
| **Facial** | Câmera frontal com detecção de malha facial (ML Kit) e captura automática quando o rosto está bem posicionado. | JPEG |

### Regras de decisão

- **Vivacidade (AirSnap)**: cada captura traz um score de vivacidade (0–1; dedos reais ficam entre ~0,97 e 0,99999). Abaixo do mínimo (`AIRSNAP_LIVENESS_MIN`, padrão 0,9) o envio fica bloqueado. Sem score informado, a captura também é recusada.
- **Vários dedos no BioCapture**: as buscas rodam em paralelo e os resultados são agrupados por pessoa. Só há identificação quando a mesma pessoa aparece na **maioria** dos dedos (ex.: 3 de 4) e sem empate; caso contrário o resultado é "inconclusivo".
- **Datavalid**: considera-se confirmado quando a probabilidade retornada é "Alta" ou "Altíssima".
- **Cadastro de digitais**:
  - dedos com NFIQ2 abaixo de 35 ficam fora do envio, com o aviso de recapturar (sem NFIQ2, como no USB, não há bloqueio);
  - antes de gravar, cada dedo é buscado no `/searchFingerprint`; se algum bater com **outro** CPF, um diálogo mostra quem é e pede confirmação (match com o próprio CPF é recadastro e não gera aviso);
  - no leitor USB, o dedo é escolhido na tela inicial.
- **Cadastro facial**: a API recusa (HTTP 409) uma face já cadastrada para outro identificador; a mensagem aparece na tela.
- **Resultado do cadastro**: "Pessoa cadastrada" (HTTP 201) ou "Cadastro atualizado" (HTTP 200).

## Estrutura

```
lib/
  config.dart                 configuração por --dart-define
  theme.dart                  cores e tema
  screens/                    home, câmera de digitais, USB, facial
  services/
    verification.dart         verificação unificada (BioCapture/Datavalid) e fusão de dedos
    biocapture_api.dart       /searchFingerprint, /searchFace e /register
    registration.dart         cadastro: duplicidade de digitais e regra de qualidade
    datavalid.dart            payloads e respostas do Datavalid v5
    airsnap.dart              ponte com o SDK Tech5
    api_error.dart            erros tipados com mensagem para o usuário
  widgets/                    banner da fonte/cadastro, card/diálogo de resultado, confirmação de foto, aviso de duplicidade
  painters/                   guias e malha da captura facial
android/app/src/main/
  kotlin/.../MainActivity.kt          registra os canais
  kotlin/.../AirSnapCapture.kt        canal com.example.biocapture/airsnap
  kotlin/.../DigitalPersonaCapture.kt canal com.example.biocapture/digitalpersona
  java/ai/tech5/finger/               tela de captura do Tech5 (código do SDK)
```

## Configuração

Definida em tempo de build com `--dart-define`:

| Variável | Padrão | Uso |
| --- | --- | --- |
| `BIOCAPTURE_BASE_URL` | `https://biocapture.rwagnervm.com` | URL da API BioCapture |
| `BIOCAPTURE_API_KEY` | vazio | Chave enviada no header `X-API-Key` às chamadas do BioCapture. Obrigatória quando a API roda com `AUTH_ENABLED=true` |
| `AIRSNAP_LIVENESS_MIN` | `0.9` | Vivacidade mínima do AirSnap; `0` desliga |

```bash
flutter build apk --release --dart-define=BIOCAPTURE_BASE_URL=https://outra-api.exemplo.com
```

### Autenticação com a API

A API BioCapture exige uma chave (`API_KEYS` no `.env` do servidor) no header `X-API-Key`. O app a lê em tempo de build. Para não deixar a chave no histórico do shell nem no repositório, use um arquivo local (já ignorado, ver `.gitignore`):

```json
// dart_defines.local.json
{ "BIOCAPTURE_API_KEY": "<mesma chave de API_KEYS>" }
```

```bash
flutter build apk --release --dart-define-from-file=dart_defines.local.json
```

Sem a chave, o app não envia o header e recebe **401** de uma API protegida (a mensagem na tela cita a chave de API). As chamadas ao Datavalid não levam a chave.

> A chave fica embutida no APK e pode ser extraída por quem tiver o arquivo. Ela barra o acesso anônimo à API, mas não substitui login por operador. Para trocar a chave: acrescente a nova em `API_KEYS` no servidor, publique o app novo e só então remova a antiga.

## Requisitos

- Flutter 3.44+ e JDK 17.
- Plugin Futronic ao lado deste projeto, em `../futronic_fingerprint_scanner` ([repositório](https://github.com/rwagnervm/futronic_fingerprint_scanner)). Ele é referenciado pelo `pubspec.yaml` e pelo `android/settings.gradle.kts`.
- Aparelho Android **ARM** (arm64-v8a ou armeabi-v7a). O T5AirSnap não roda em x86, por isso o APK não inclui essas ABIs e emuladores x86 não executam a captura por câmera.

## Build e instalação

```bash
flutter pub get
flutter build apk --release
adb install -r --user 0 build/app/outputs/flutter-apk/app-release.apk
```

- **Use o build release** para testar o AirSnap: com depurador conectado, o SDK detecta o debugger e encerra com SIGSEGV.
- `--user 0` evita erro em aparelhos Samsung com Pasta Segura.
- Para APKs menores por arquitetura: `flutter build apk --release --split-per-abi`.

### Pacote, assinatura e licença do Tech5

A licença do T5AirSnap é vinculada ao **applicationId + chave de assinatura + aparelho**. Por isso:

- o `applicationId` é `com.enrollmentsystem`, o mesmo do app React Native EnrollmentSystem e do airsnap_datavalid. **Instalar o BioCapture substitui esses apps no aparelho** (o `adb install -r` mantém os dados);
- o APK é assinado com `android/app/debug.keystore` (o mesmo do app React Native). Trocar a chave invalida a licença; para distribuição, combine uma nova chave com a Tech5 e mantenha-a fora do repositório;
- o `namespace` (pacote do código Kotlin e da classe `R`) continua `com.example.biocapture`.

Se a captura por câmera falhar, o SDK grava logs em `/sdcard/Android/data/com.enrollmentsystem/cache/airsnap_log.txt` e `logSdk.txt` (remova licenças e identificadores antes de compartilhar).

## Testes e CI

```bash
flutter analyze
flutter test
```

Os testes cobrem payloads e respostas do Datavalid, fusão de dedos, paralelismo das buscas, mapeamento de erros, regra de vivacidade, cadastro (payload, 201/200/409, duplicidade e regra de NFIQ2), a tela inicial e a tela de câmera em consulta e cadastro (com o canal nativo do AirSnap simulado).

O workflow [`.github/workflows/flutter.yml`](.github/workflows/flutter.yml) roda analyze, testes e o build release, baixando o plugin Futronic do GitHub (a versão publicada, não a cópia local).

## Limitações conhecidas

- **`targetSdk 33`**: o SDK fechado da Futronic (`UsbDeviceDataExchangeImpl`) cria, ao iniciar o app, um `PendingIntent` mutável com Intent implícita, que o Android bloqueia a partir do `targetSdk 34` — o app fecharia ao abrir. Instalação por adb/sideload funciona normalmente; a publicação na Play Store depende de um SDK atualizado da Futronic.
- **Datavalid em ambiente de demonstração**: token e bloco de privacidade públicos do SERPRO estão em `lib/services/datavalid.dart`, e a quota é baixa (HTTP 429 após poucas chamadas). Em produção, as chamadas devem passar pela API BioCapture, que guarda as credenciais e registra o consentimento.
- **Autenticação por chave única**: o app envia a mesma API key em todas as instalações (ver "Autenticação com a API"). Revogar o acesso de um aparelho específico exige trocar a chave de todos; login por operador (OIDC) resolveria isso.

## Arquivos que não ficam no repositório

Por licença, o repositório não inclui os SDKs e modelos proprietários. Copie-os antes de compilar:

- `android/app/libs/`: `T5AirSnap-release.aar`, `t5ncnn-release.aar`, `t5opencv-release.aar` (Tech5) e `dpuareu.jar` (DigitalPersona);
- `android/app/src/main/jniLibs/`: bibliotecas nativas `.so` do DigitalPersona (U.are.U);
- `android/app/src/main/assets/models/`: modelos NCNN do Tech5 (cópia de `models/`);
- `dart_defines.local.json`: chave da API (`BIOCAPTURE_API_KEY`), usada com `--dart-define-from-file`;
- o plugin `../futronic_fingerprint_scanner` (dependência por caminho relativo, ver `pubspec.yaml`).
