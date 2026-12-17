# DEV-FIN-01A — Remediação de dependências e baseline .NET 10

Baseline Git: `e3eca2e9ffe26ddc8142eb4a7c03c1cce88e0634`, mesma SHA da `main` local e remota na abertura. O FIN-00 e o roadmap foram consultados na pasta do chat. A especificação FIN-12 não estava disponível no caminho original nesta execução. A fonte de escopo para a correção foi o anexo DEV-FIN-01A.

## Dependências e artefatos

| Superfície | Antes | Candidato e justificativa |
|---|---|---|
| API e integração HTTP | `JwtBearer 10.0.10 → IdentityModel.Tokens 8.19.2 → Microsoft.Bcl.Cryptography 10.0.2` | `JwtBearer` e `Mvc.Testing` em 10.0.16. O JwtBearer atualizado ainda traz IdentityModel 8.19.2. A referência direta na API resolve Cryptography 10.0.16 tanto na API quanto na integração, preservando as versões de IdentityModel. O `.deps.json` publicado confirma as versões 10.0.16 da autenticação e de Cryptography. [CVE-2026-128145](https://github.com/advisories/GHSA-jhxf-6qff-p2jg) |
| Web e unitários | `Components.Forms 10.0.10 → Microsoft.Extensions.Validation 10.0.10` | Referências Blazor atualizadas para 10.0.16. Forma e Validation resolvem transitivamente para o patch, com runtime WASM 10.0.16 confirmado no JavaScript publicado. [CVE-2026-136568](https://github.com/advisories/GHSA-rqwp-67g9-2w53) |
| Infrastructure e ferramentas de bootstrap | SqlClient 6.1.1 resolve Cryptography 9.0.4 quando a API não participa do grafo | Versão mantida nesses projetos, fora da faixa deste advisory. Infrastructure, Application, Domain, Contracts e as duas ferramentas não têm advisories na auditoria do candidato. |
| SDK e Dockerfiles | SDK mínimo 10.0.400, SDK local do FIN-00 10.0.401 e ASP.NET runtime das imagens API/migrations 10.0.10 | SDK mínimo 10.0.405 e bases fixadas por tag de patch + digest para API, Web e migrations. O manifesto Linux/amd64 do SDK anuncia SDK 10.0.405 e runtimes 10.0.16. O manifesto ASP.NET anuncia ASP.NET Core e .NET Runtime 10.0.16. A imagem final do Web continua Nginx e entrega o runtime WASM publicado. [Metadados da Microsoft](https://builds.dotnet.microsoft.com/dotnet/release-metadata/10.0/releases.json) |
| EF Core | EF/tools 10.0.10 | Mantidos. Bundle gerado com SDK 10.0.405 e liveness de CLI verificada em Ubuntu com `--help`. A versão 10.0.10 impressa é do EF, não do runtime. A saída de `--help` não executa migrações. |
| Gateway Node 24 | Auditoria do lock sem dev reportou 14 alertas: 1 crítico, 8 altos e 5 moderados | Mantém `whatsapp-web.js` 1.34.7 e Express 5.2.1. Atualiza o override existente de Puppeteer para 25.13.0, com Chromium BiDi e Zod corrigidos no lock; atualiza `unzipper` 0.12.5 e o `glob` de `archiver-utils` para 14.0.6. O novo grafo elimina `cross-spawn` e resolve `body-parser` 2.4.0 e `ws` 8.23.2. A troca de linha do glob é limitada ao consumidor que trazia a cadeia de auditoria. Dependências de código da aplicação continuam na mesma linha. [Audit do npm](https://docs.npmjs.com/cli/v11/commands/npm-audit) |

## Validação

| Verificação | Evidência |
|---|---|
| Restore | `dotnet restore Detara.sln -m:1 -p:NuGetAuditMode=all` com SDK 10.0.405, sem avisos NU1903. |
| Auditoria .NET | `dotnet list Detara.sln package --vulnerable --include-transitive --format json --no-restore`. Baseline: quatro ocorrências altas em quatro projetos, referentes aos dois advisories acima. Candidato: nenhuma ocorrência conhecida reportada nos dez projetos. Fontes de auditoria preservadas. |
| Build e testes .NET | Release completo, 0 avisos e 0 erros. `dotnet test Detara.sln --configuration Release --no-build --no-restore`: 329 unitários e 660 integrações, 0 falhas, 0 ignorados. A suíte inclui autenticação/refresh, Platform/MFA, isolamento, capabilities, assinatura, fluxos operacionais, Financeiro, despesas, dashboard, relatórios e integrações mockadas. |
| Formatação, diff e EF | `dotnet format Detara.sln --verify-no-changes --no-restore`, `git diff --check` e `dotnet ef migrations has-pending-model-changes` com os projetos reais e `DetaraDbContext` em Testing. Sem alterações pendentes no modelo. |
| Artefatos e smoke local | Publicação API/Web e geração do bundle Linux concluídas. API publicada em loopback: `GET /health/live` 200 e financeiro anônimo 401. Web servido localmente: app shell, manifesto PWA e JS do runtime 10.0.16 retornaram 200. Bundle Linux em Ubuntu retornou ajuda sem abrir conexão com banco. |
| Gateway | `npm ci --ignore-scripts`, `npm test` com 60 aprovações e `npm audit --omit=dev` sem vulnerabilidades reportadas. O teste de compactação normal confirmou o uso de glob com archiver/unzipper. O gateway iniciado em loopback retornou 401 sem token e 200 com token sintético no healthz. npm ainda sinaliza que fluent-ffmpeg 2.1.3 está descontinuado, uma dependência já existente do WhatsApp. O lockfile foi revalidado com npm 11.19.1, a versão do CI, que inclui a dependência opcional bare-events 2.10.3. As sessões dos testes são sintéticas. |
| Docker e SQL Server | O daemon Docker Desktop Linux não estava disponível neste ambiente. Manifestos foram consultados no MCR e os artefatos locais foram verificados. O workflow CI builda API/Web/gateway/migrations. A checagem acrescentada consulta os runtimes de API/migrations, o manifesto NuGet da API, o WASM na imagem Web e a ajuda do bundle, com rede desabilitada para esses comandos. SQL Server real e smoke de migration contra banco descartável não foram executados. As fixtures financeiras usam SQLite. |
| Publicação e produção | O resultado de CI do candidato fica anexado ao PR. Esta alteração não publica release nem inspeciona runtime atual de produção. |

## Critério de liberação

Revisar o resultado dos jobs `dotnet` e `containers`, incluindo o teste existente de Chromium. A eventual liberação precisa de aceite explícito da limitação de SQL Server desta etapa. Para DEV-FIN-01B, o SQL Server real permanece pré-requisito. Após um deploy autorizado em outra etapa, conferir digest dos containers em execução, `dotnet --list-runtimes` nas imagens .NET, versão do WASM servido, health/smoke autenticado, bundle e início do gateway. Monitorar a operação do João no período acordado.

Nenhuma regra, contrato ou estrutura financeira foi implementada. Nenhuma migration nova, alteração de modelo, mudança de configuração produtiva, escrita em banco operacional, merge ou deploy faz parte da entrega.

Validação complementar do SQL Server: [DEV-FIN-01A.1](DEV-FIN-01A-1-SQL-SERVER.md).
