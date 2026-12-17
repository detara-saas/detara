using Detara.Application.Abstracoes;
using Detara.Infrastructure.Persistencia;
using Microsoft.Data.SqlClient;
using Microsoft.Data.Sqlite;
using Microsoft.EntityFrameworkCore;

namespace Detara.IntegrationTests;

internal sealed class BancoFinanceiroQa(bool aceitarVariavelLegada = false) : IAsyncDisposable
{
    private const string VariavelSql = "DETARA_FIN_TEST_SQL";
    private readonly string? _sql = ObterConexaoSql(aceitarVariavelLegada);
    private readonly SqliteConnection _sqlite = new("Data Source=:memory:");
    private readonly string _nomeBanco = $"DetaraFinQa_{Guid.NewGuid():N}";

    public bool UsaSqlServer => _sql is not null;

    public void Abrir()
    {
        if (!UsaSqlServer)
            _sqlite.Open();
    }

    public void Configurar(DbContextOptionsBuilder opcoes)
    {
        if (_sql is null)
        {
            opcoes.UseSqlite(_sqlite);
            return;
        }

        var sql = new SqlConnectionStringBuilder(_sql)
        {
            InitialCatalog = _nomeBanco
        };
        opcoes.UseSqlServer(sql.ConnectionString);
    }

    public DbContextOptions<DetaraDbContext> CriarOpcoes()
    {
        var opcoes = new DbContextOptionsBuilder<DetaraDbContext>();
        Configurar(opcoes);
        return opcoes.Options;
    }

    public async Task InicializarAsync(DetaraDbContext db)
    {
        Assert.Equal(UsaSqlServer ? "Microsoft.EntityFrameworkCore.SqlServer" : "Microsoft.EntityFrameworkCore.Sqlite",
            db.Database.ProviderName);
        if (_sql is null)
        {
            await db.Database.EnsureCreatedAsync();
            return;
        }

        Assert.Equal(_nomeBanco, db.Database.GetDbConnection().Database);
        if (!File.Exists("/.dockerenv"))
        {
            await db.Database.MigrateAsync();
            return;
        }

        var modelo = await ObterModeloAsync(_sql);
        await ExecutarNoMasterAsync(_sql, $"""
            RESTORE DATABASE [{_nomeBanco}]
            FROM DISK = N'/var/opt/mssql/data/{modelo}.bak'
            WITH MOVE N'{modelo}' TO N'/var/opt/mssql/data/{_nomeBanco}.mdf',
                 MOVE N'{modelo}_log' TO N'/var/opt/mssql/data/{_nomeBanco}_log.ldf';
            """);
    }

    public async ValueTask DisposeAsync()
    {
        await _sqlite.DisposeAsync();
        if (_sql is null || !File.Exists("/.dockerenv"))
            return;

        using var banco = new SqlConnection(new SqlConnectionStringBuilder(_sql) { InitialCatalog = _nomeBanco }.ConnectionString);
        SqlConnection.ClearPool(banco);
        await ExecutarNoMasterAsync(_sql, $"""
            IF DB_ID(N'{_nomeBanco}') IS NOT NULL
            BEGIN
                ALTER DATABASE [{_nomeBanco}] SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
                DROP DATABASE [{_nomeBanco}];
            END
            """);
    }

    private static readonly SemaphoreSlim TravaModelo = new(1);
    private static string? _modelo;

    private static async Task<string> ObterModeloAsync(string conexao)
    {
        await TravaModelo.WaitAsync();
        try
        {
            if (_modelo is not null)
                return _modelo;

            var nome = $"DetaraFinQa_{Guid.NewGuid():N}";
            var sql = new SqlConnectionStringBuilder(conexao) { InitialCatalog = nome };
            var opcoes = new DbContextOptionsBuilder<DetaraDbContext>().UseSqlServer(sql.ConnectionString).Options;
            await using var db = new DetaraDbContext(opcoes, new UsuarioSistema());
            await db.Database.MigrateAsync();
            await ExecutarNoMasterAsync(conexao,
                $"BACKUP DATABASE [{nome}] TO DISK = N'/var/opt/mssql/data/{nome}.bak' WITH COPY_ONLY, CHECKSUM;");
            return _modelo = nome;
        }
        finally
        {
            TravaModelo.Release();
        }
    }

    private static async Task ExecutarNoMasterAsync(string conexao, string sql)
    {
        await using var db = new SqlConnection(conexao);
        await db.OpenAsync();
        await using var comando = db.CreateCommand();
        comando.CommandText = sql;
        comando.CommandTimeout = 90;
        await comando.ExecuteNonQueryAsync();
    }

    private sealed class UsuarioSistema : IUsuarioContexto
    {
        public Guid EmpresaId => Guid.Empty;
        public Guid UsuarioId => Guid.Empty;
        public bool EstaAutenticado => false;
    }

    private static string? ObterConexaoSql(bool aceitarVariavelLegada)
    {
        var entrada = Environment.GetEnvironmentVariable(VariavelSql);
        if (entrada is null && aceitarVariavelLegada)
            entrada = Environment.GetEnvironmentVariable("DETARA_QUICK_ENTRY_TEST_SQL");
        if (entrada is null)
            return null;

        if (string.IsNullOrWhiteSpace(entrada))
            throw new InvalidOperationException("A execução SQL de QA foi solicitada sem conexão.");

        var sql = new SqlConnectionStringBuilder(entrada);
        const string prefixo = "127.0.0.1,";
        if (!sql.DataSource.StartsWith(prefixo, StringComparison.Ordinal) ||
            !ushort.TryParse(sql.DataSource.AsSpan(prefixo.Length), out var porta) || porta < 1024 ||
            (porta == 1433 && !File.Exists("/.dockerenv")) || !string.Equals(sql.InitialCatalog, "master", StringComparison.OrdinalIgnoreCase) ||
            sql.IntegratedSecurity || string.IsNullOrWhiteSpace(sql.UserID) ||
            string.IsNullOrWhiteSpace(sql.Password) || !string.IsNullOrEmpty(sql.AttachDBFilename) ||
            !string.IsNullOrEmpty(sql.FailoverPartner))
            throw new InvalidOperationException("Informe apenas o SQL QA descartável publicado em porta própria de loopback.");

        return sql.ConnectionString;
    }
}
