#requires -Version 7.0
[CmdletBinding()]
param(
    [string] $ResultsDirectory = (Join-Path ([IO.Path]::GetTempPath()) ('detara-fin-sql-' + [guid]::NewGuid().ToString('N')))
)
$ErrorActionPreference = 'Stop'

function Invoke-Docker {
    & docker @args
    if ($LASTEXITCODE -ne 0) { throw "Docker falhou na operação $($args[0]) (exit $LASTEXITCODE)." }
}

$root = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../..')).Path
$imageRef = Select-String -LiteralPath (Join-Path $root 'compose.production.yml') -Pattern '^\s+image: (mcr\.microsoft\.com/mssql/server:[\w.\-]+@sha256:[0-9a-f]{64})\s*$'
$sdkRef = Select-String -LiteralPath (Join-Path $root 'src/Detara.Api/Dockerfile') -Pattern '^FROM (mcr\.microsoft\.com/dotnet/sdk:[\w.\-]+@sha256:[0-9a-f]{64}) AS build$'
if (@($imageRef).Count -ne 1 -or @($sdkRef).Count -ne 1) { throw 'As imagens SQL e SDK precisam estar fixadas por digest no repositório.' }
if ((Invoke-Docker info --format '{{.OSType}}') -ne 'linux') { throw 'Use um Docker local com engine Linux.' }
$endpoint = Invoke-Docker context inspect --format '{{.Endpoints.docker.Host}}'
if ($env:DOCKER_HOST -or $env:DOCKER_CONTEXT -or $endpoint -notmatch '^(npipe:/{4}\.\/pipe/|unix:///)') {
    throw 'O roteiro exige um contexto Docker local, sem DOCKER_HOST ou DOCKER_CONTEXT.'
}

$name = 'detara-fin-qa-' + [guid]::NewGuid().ToString('N')
$labelFilter = "detara.disposable=$name"
$image = $imageRef.Matches[0].Groups[1].Value
$sdk = $sdkRef.Matches[0].Groups[1].Value
$testImage = "${name}:tests"
$password = 'Qa1!' + [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(24))
$previous = @{}
foreach ($key in 'MSSQL_SA_PASSWORD','SQLCMDPASSWORD','DETARA_FIN_TEST_SQL') {
    $previous[$key] = [Environment]::GetEnvironmentVariable($key)
}

Push-Location $root
try {
    New-Item -ItemType Directory -Path $ResultsDirectory -Force | Out-Null
    $results = (Resolve-Path -LiteralPath $ResultsDirectory).Path
    $trxPath = Join-Path $results 'financeiro-sql.trx'
    if (Test-Path -LiteralPath $trxPath) { throw 'Informe um diretório de resultados sem um TRX anterior.' }

    Invoke-Docker build --file scripts/qa/Dockerfile.financeiro-sql --build-arg "SDK_IMAGE=$sdk" --label $labelFilter --tag $testImage .
    $env:MSSQL_SA_PASSWORD = $password
    $env:SQLCMDPASSWORD = $password
    $id = Invoke-Docker run --detach --name $name --network none --label $labelFilter --memory 2560m --tmpfs '/var/opt/mssql/data:rw,size=768m,uid=10001,gid=0,mode=0770' -e ACCEPT_EULA=Y -e MSSQL_PID=Express -e MSSQL_SA_PASSWORD $image
    $env:DETARA_FIN_TEST_SQL = "Server=127.0.0.1,1433;Database=master;User Id=sa;Password=$password;Encrypt=True;TrustServerCertificate=True;Connect Timeout=15"

    $deadline = (Get-Date).AddMinutes(3)
    do {
        $server = & docker exec -e SQLCMDPASSWORD $id /opt/mssql-tools18/bin/sqlcmd -S 'tcp:127.0.0.1,1433' -U sa -C -b -h -1 -W -Q "SET NOCOUNT ON; SELECT SERVERPROPERTY('ProductVersion'), SERVERPROPERTY('Edition');" 2>$null
        if ($LASTEXITCODE -eq 0) { break }
        Start-Sleep -Seconds 2
    } while ((Get-Date) -lt $deadline)
    if ($LASTEXITCODE -ne 0) { throw 'SQL Server QA não respondeu ao health check.' }
    Write-Host "SQL Server QA $server | $image | loopback isolado"

    $filter = 'FullyQualifiedName~FinanceiroPersistenciaTests|FullyQualifiedName~DespesasPersistenciaTests|(FullyQualifiedName~DespesasApiTests&(FullyQualifiedName~CriarEditarPagarEstornarCancelar|FullyQualifiedName~IdsDeOutroTenant|FullyQualifiedName~Listagens_Isoladas|FullyQualifiedName~Recorrencia_CriaContaInicial))|FullyQualifiedName~AtendimentoRapidoPersistenciaTests|(FullyQualifiedName~ClientesVeiculosAutorizacaoTests&FullyQualifiedName~AtendimentoRapido)|FullyQualifiedName~UsuarioSemPermissaoFinanceiraDeMutacao_Recebe403|FullyQualifiedName~DashboardOperacionalTests|(FullyQualifiedName~RelatoriosApiTests&(FullyQualifiedName~Caixa_DatasReais|FullyQualifiedName~TenantB_NuncaContamina|FullyQualifiedName~SemFinanceiro_NaoConsulta))'
    $argsTeste = @(
        'run', '--rm', '--network', "container:$id", '-e', 'DETARA_FIN_TEST_SQL',
        '--mount', "type=bind,source=$results,target=/evidence", $testImage,
        'dotnet', 'vstest', 'tests/Detara.IntegrationTests/bin/Release/net10.0/Detara.IntegrationTests.dll',
        "/TestCaseFilter:$filter", '/Logger:trx;LogFileName=financeiro-sql.trx', '/ResultsDirectory:/evidence',
        '--Blame:CollectHangDump;TestTimeout=3m', '--', 'xUnit.ParallelizeTestCollections=false'
    )
    Invoke-Docker @argsTeste
    if (!(Test-Path -LiteralPath $trxPath)) { throw 'O executor terminou sem produzir o TRX exigido.' }
    [xml] $trx = Get-Content -LiteralPath $trxPath -Raw
    $counters = $trx.TestRun.ResultSummary.Counters
    if ([int] $counters.executed -le 0 -or [int] $counters.executed -ne [int] $counters.total -or [int] $counters.passed -ne [int] $counters.total) {
        throw 'A suíte SQL não executou todos os casos selecionados.'
    }
}
finally {
    try {
        $owned = Invoke-Docker ps -aq --filter "label=$labelFilter"
        if ($owned) {
            if (@($owned).Count -ne 1 -or (Invoke-Docker inspect --format '{{.Name}}' $owned) -ne "/$name") {
                throw 'Identidade inesperada, nenhum recurso foi removido.'
            }
            Invoke-Docker rm -f -v $owned | Out-Null
            if (Invoke-Docker ps -aq --filter "label=$labelFilter") { throw 'O contêiner QA ainda existe.' }
            Write-Host "Contêiner QA removido: $name"
        }
        $ownedImage = Invoke-Docker image ls -q --filter "label=$labelFilter"
        if ($ownedImage -and (Invoke-Docker image inspect --format '{{index .Config.Labels "detara.disposable"}}' $testImage) -eq $name) {
            Invoke-Docker image rm $testImage | Out-Null
        }
    }
    finally {
        foreach ($key in $previous.Keys) { [Environment]::SetEnvironmentVariable($key, $previous[$key]) }
        Pop-Location
    }
}
