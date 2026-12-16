# DEV-FIN-01A.1 — Homologação no SQL Server descartável

Base homologada: `8a5431edfecf42dfb1e6cdf11323d90ad9b4eb3f`, head da DEV-FIN-01A no [PR #80](https://github.com/detara-saas/detara/pull/80). CI da base: [49711163018](https://github.com/detara-saas/detara/actions/runs/49711163018). A revisão complementar altera fixtures, rotina de QA e documentação. [Relatório da remediação](DEV-FIN-01A-SECURITY-BASELINE.md).

## Banco, schema e upgrade

- **PASS · Banco vazio.** SQL Server Express 64-bit `16.0.4265.3`, compatibilidade 160, no digest `sha256:ba4c8329f48fb8f02e1416be6a930ebfd71268caee78aa985f3af4315e457c89` do Compose versionado. O bundle aplicou as 33 migrations e registrou no histórico a última `20261020013714_AddQuickServiceEntry`. A versão operacional da VPS está fora do alcance da validação.
- **PASS · Integridade do schema.** Catálogo SQL confirmou unicidade por empresa e OS, chave de atendimento rápido filtrada por presença da solicitação, unicidade da despesa recorrente por competência e unicidade do pagamento confirmado. FKs compostas verificadas por catálogo estão ativas e confiáveis, com `NO_ACTION`. Campos monetários inspecionados são `decimal(18,2)`. `DBCC CHECKDB WITH NO_INFOMSGS, ALL_ERRORMSGS` retornou sucesso no banco vazio, no banco da imagem e no de upgrade.
- **PASS · Artefato candidato.** Imagem construída com o Dockerfile versionado, digest local `sha256:55ac6112928ac152059b89f2522623e3b5c9f8afd41a5218a81f54cc1cbc35f2`. `dotnet --list-runtimes` retornou ASP.NET Core e .NET Runtime 10.0.16. A imagem aplicou a cadeia em banco exclusivo e, no segundo comando, reportou zero migrations pendentes.
- **PASS · Upgrade e reexecução.** Bundle gerado da FIN-00 `e3eca2e9ffe26ddc8142eb4a7c03c1cce88e0634`, SHA-256 `504fa26813b5e19d1304868fa4c800ccda58cfdaaad4cbe8730e53ad10336d1c9`. O CLI candidato em Linux, SHA-256 `d1f3b9c987e47160f01b52c4f2ff744e880db1c561754709761302596afc9710`, foi aplicado duas vezes após o seed sintético. Antes, depois e na reaplicação: 33 migrations, dois tenants, duas OS, dois pagamentos de recebível e um pagamento de despesa. Conta a receber de R$ 120,10 com R$ 40,25 recebido. Despesa de R$ 65,50 com R$ 63,50 pago. O hash SHA-256 do histórico e das linhas de sete tabelas, serializadas com ordem por ID, permaneceu `2a4bfa31b78099d506025be03073f42b392718645fa606020e911ede917b9ffb`.
- **PASS · Modelo.** `dotnet ef migrations has-pending-model-changes --project src/Detara.Infrastructure/Detara.Infrastructure.csproj --startup-project src/Detara.Api/Detara.Api.csproj --context DetaraDbContext --configuration Release --no-build` retornou ausência de mudanças pendentes. Os arquivos de migrations não mudaram.

## Regressão SQL

As fixtures selecionadas exigem `Microsoft.EntityFrameworkCore.SqlServer` em modo SQL, inclusive nas APIs hospedadas por `WebApplicationFactory`. A execução em Docker aplica as migrations a um único banco modelo sem dados e restaura uma cópia exclusiva para cada cenário. A ausência de configuração SQL nas execuções normais preserva SQLite. O TRX SQL é uma repetição de parte da suíte, com os mesmos testes e três casos acrescentados. As policies HTTP são executadas com autenticação de fixture.

| Cenário | Resultado SQL Server | Evidência |
|---|---|---|
| OS normal e recebimentos | PASS · 13 | Finalização cria uma conta, retirada e preparo repetido preservam unicidade, total zero não gera cobrança. Baixa parcial de R$ 40,25, complemento de R$ 59,75, rejeição de excesso, estorno, versão otimista, rollback e isolamento A/B. |
| Atendimento rápido e autorização financeira (HTTP) | PASS · 18 | Criação concluída, quitação, replay idêntico, conflito com payload diferente, veículo ON/OFF, rejeição de referências de outro tenant, permissões compostas e HTTP 403 para baixa, estorno e vencimento sem permissão. |
| Atendimento rápido (persistência) | PASS · 3 | Índice SQL impede duplicação na disputa de contextos; falha de pagamento e colisão não deixam OS, conta ou pagamento parciais. Taxa, fuso e estorno preservam o resultado esperado. |
| Despesas e recorrência (HTTP) | PASS · 12 | Criação, pagamento e estorno no fluxo atual, conflito de versão, IDs cruzados, filtro e materialização inicial. |
| Despesas e recorrência (persistência) | PASS · 10 | Índice de um pagamento confirmado, FKs compostas, edição concorrente, estorno, recorrência idempotente e ausência de duplicação. |
| Dashboard | PASS · 10 | Cálculos, ticket, filtros, séries, isolamento e visibilidade por permissão. |
| Relatórios (HTTP) | PASS · 7 | Leitura de caixa e histórico de estorno, visões por tenant e política financeira. |

**Total SQL:** 73 executados, 73 aprovados, 0 falhas, 0 ignorados em 7 min 26 s. SHA-256 do TRX `24ee37cf715e12bf7a4db4363b4a3dceb2f124922738261eb8390713a5cc36a6`. Foram 70 casos existentes e três acrescentados. As três adições cobrem baixa parcial/complemento, comportamento da escala decimal e o índice filtrado de pagamento confirmado. A execução final usou o código de testes do commit `ce6cf86a37a0dff5b5767fcd9ab9b7f2f89c7276`.

**Comportamento legado confirmado.** O recebimento ordinário aceitou R$ 10,125 e persistiu R$ 10,13 em SQL Server, tanto na baixa quanto no acumulado. A mesma entrada permanece com três casas em SQLite. A quitação de uma despesa ainda consome todo o estado da obrigação mesmo quando o valor pago difere do nominal. A idempotência do recebimento normal e a divergência de métrica bruto/líquido permanecem como achados do FIN-00. O escopo da homologação preserva essas regras. As falhas anteriores à execução final foram de preparação/limpeza da fixture, sem regressão funcional demonstrada.

## Reexecução e limpeza

Requer PowerShell 7, Docker local com engine Linux e acesso às fontes de dependências durante a construção da imagem de testes. A partir do checkout:

```powershell
pwsh -File scripts/qa/financeiro-sql.ps1
```

O roteiro lê os digests do Compose SQL e do SDK da API, constrói a imagem de testes, cria SQL Express com `--network none`, armazenamento temporário em memória e sem porta no host, associa a suíte ao namespace de rede do SQL e testa o health em loopback. Ele entrega o TRX em uma pasta temporária, ou no destino indicado por `-ResultsDirectory`. Confere provider na inicialização, valida que a seleção de testes foi executada e limpa o contêiner, volumes anônimos e a tag de testes pela identidade exclusiva. A rodada final confirmou a remoção do contêiner `detara-fin-qa-6deeed810320411badd4276543e796bd`. Credenciais efêmeras passam no ambiente do processo, sem argumentos de senha. O banco e a porta temporários da primeira tentativa Windows também foram removidos, junto com o arquivo local de credencial. A tentativa Windows foi interrompida após lentidão no encaminhamento de portas e não entra nas contagens.

Para repetir o upgrade, gerar bundles pelo `dotnet ef migrations bundle --target-runtime linux-x64 --self-contained` em checkouts separados da baseline e do candidato. No mesmo SQL descartável, aplicar a baseline a um banco novo, inserir somente dados sintéticos de OS, recebíveis, categorias, despesas e pagamentos em dois tenants, e guardar contagens, totais, hash ordenado e `__EFMigrationsHistory`. Para inserir em tabelas com índices filtrados via `sqlcmd`, usar `-I` e habilitar `QUOTED_IDENTIFIER`, `ANSI_NULLS` e `ARITHABORT`. Aplicar candidato duas vezes e exigir igualdade dos snapshots. A aplicação do bundle e o `sqlcmd` recebem a conexão QA via ambiente. Para validar a imagem, usar o Dockerfile de migrations, conectar o contêiner candidato à rede do SQL QA e executar a mesma checagem de histórico e `CHECKDB`.

## Regressão geral e parecer

Restore com auditoria transitiva, build Release sem avisos nem erros, `dotnet format --verify-no-changes`, verificação EF e `git diff --check` aprovados. A suíte geral passou com 329 unitários e 663 de integração, sem falhas ou ignorados. Gateway: 60 aprovados, sem falhas ou ignorados. O incremento de 660 para 663 é a cobertura adicional. O subconjunto SQL não foi somado à suíte geral. Nova auditoria online examinou os dez projetos .NET sem apontar alertas, e a auditoria npm de produção também retornou zero. O CI do HEAD final está no histórico de checks do PR.

**GATE SQL SERVER APROVADO** para schema, migrations, upgrade sintético e os cenários financeiros homologados na revisão candidata. A rotina SQL não substitui a validação das novas regras que forem introduzidas pela DEV-FIN-01B.

Nenhum acesso a produção, VPS, backup real ou banco operacional. Nenhum merge, deploy, mudança de modelo, regra de domínio ou contrato público. A decisão de liberar permanece com o responsável.
