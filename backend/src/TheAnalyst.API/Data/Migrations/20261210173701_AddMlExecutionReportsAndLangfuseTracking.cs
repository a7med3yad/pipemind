using System;
using Microsoft.EntityFrameworkCore.Migrations;

#nullable disable

namespace TheAnalyst.API.Data.Migrations
{
    /// <inheritdoc />
    public partial class AddMlExecutionReportsAndLangfuseTracking : Migration
    {
        /// <inheritdoc />
        protected override void Up(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.AddColumn<string>(
                name: "LangfuseSessionId",
                table: "Experiments",
                type: "character varying(128)",
                maxLength: 128,
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "LangfuseTraceId",
                table: "Experiments",
                type: "character varying(128)",
                maxLength: 128,
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "LangfuseSessionId",
                table: "AgentRuns",
                type: "character varying(128)",
                maxLength: 128,
                nullable: true);

            migrationBuilder.AddColumn<string>(
                name: "LangfuseTraceId",
                table: "AgentRuns",
                type: "character varying(128)",
                maxLength: 128,
                nullable: true);

            migrationBuilder.CreateTable(
                name: "MlExecutionReports",
                columns: table => new
                {
                    Id = table.Column<Guid>(type: "uuid", nullable: false),
                    ReportName = table.Column<string>(type: "character varying(300)", maxLength: 300, nullable: false),
                    ServiceType = table.Column<string>(type: "character varying(60)", maxLength: 60, nullable: false),
                    ExecutionId = table.Column<string>(type: "character varying(128)", maxLength: 128, nullable: false),
                    ExecutionStatus = table.Column<string>(type: "character varying(40)", maxLength: 40, nullable: false),
                    ExperimentId = table.Column<Guid>(type: "uuid", nullable: true),
                    AgentRunId = table.Column<Guid>(type: "uuid", nullable: true),
                    ProcessingJobId = table.Column<Guid>(type: "uuid", nullable: true),
                    DatasetId = table.Column<Guid>(type: "uuid", nullable: true),
                    OwnerId = table.Column<Guid>(type: "uuid", nullable: false),
                    LangfuseTraceId = table.Column<string>(type: "character varying(128)", maxLength: 128, nullable: true),
                    LangfuseSessionId = table.Column<string>(type: "character varying(128)", maxLength: 128, nullable: true),
                    LangfuseTraceStatus = table.Column<string>(type: "character varying(40)", maxLength: 40, nullable: true),
                    Status = table.Column<string>(type: "character varying(30)", maxLength: 30, nullable: false),
                    PrimaryFormat = table.Column<string>(type: "character varying(20)", maxLength: 20, nullable: false),
                    AvailableFormats = table.Column<string>(type: "character varying(80)", maxLength: 80, nullable: false),
                    PdfStorageKey = table.Column<string>(type: "character varying(500)", maxLength: 500, nullable: true),
                    MarkdownStorageKey = table.Column<string>(type: "character varying(500)", maxLength: 500, nullable: true),
                    ReportPayloadJson = table.Column<string>(type: "text", nullable: true),
                    LangfuseSnapshotJson = table.Column<string>(type: "text", nullable: true),
                    StartedAt = table.Column<DateTime>(type: "timestamp with time zone", nullable: true),
                    CompletedAt = table.Column<DateTime>(type: "timestamp with time zone", nullable: true),
                    DurationMs = table.Column<long>(type: "bigint", nullable: true),
                    GeneratedAt = table.Column<DateTime>(type: "timestamp with time zone", nullable: true),
                    ErrorMessage = table.Column<string>(type: "character varying(2000)", maxLength: 2000, nullable: true),
                    PendingGeneration = table.Column<bool>(type: "boolean", nullable: false),
                    RetryCount = table.Column<int>(type: "integer", nullable: false),
                    MaxRetries = table.Column<int>(type: "integer", nullable: false),
                    LeaseOwner = table.Column<string>(type: "character varying(128)", maxLength: 128, nullable: true),
                    LeaseExpiresAt = table.Column<DateTime>(type: "timestamp with time zone", nullable: true),
                    NextRetryAt = table.Column<DateTime>(type: "timestamp with time zone", nullable: true),
                    CreatedAt = table.Column<DateTime>(type: "timestamp with time zone", nullable: false),
                    UpdatedAt = table.Column<DateTime>(type: "timestamp with time zone", nullable: true),
                    RowVersion = table.Column<long>(type: "bigint", nullable: false)
                },
                constraints: table =>
                {
                    table.PrimaryKey("PK_MlExecutionReports", x => x.Id);
                    table.ForeignKey(
                        name: "FK_MlExecutionReports_AgentRuns_AgentRunId",
                        column: x => x.AgentRunId,
                        principalTable: "AgentRuns",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.SetNull);
                    table.ForeignKey(
                        name: "FK_MlExecutionReports_AspNetUsers_OwnerId",
                        column: x => x.OwnerId,
                        principalTable: "AspNetUsers",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.Cascade);
                    table.ForeignKey(
                        name: "FK_MlExecutionReports_Datasets_DatasetId",
                        column: x => x.DatasetId,
                        principalTable: "Datasets",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.SetNull);
                    table.ForeignKey(
                        name: "FK_MlExecutionReports_Experiments_ExperimentId",
                        column: x => x.ExperimentId,
                        principalTable: "Experiments",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.SetNull);
                    table.ForeignKey(
                        name: "FK_MlExecutionReports_ProcessingJobs_ProcessingJobId",
                        column: x => x.ProcessingJobId,
                        principalTable: "ProcessingJobs",
                        principalColumn: "Id",
                        onDelete: ReferentialAction.SetNull);
                });

            migrationBuilder.CreateIndex(
                name: "IX_MlExecutionReports_AgentRunId",
                table: "MlExecutionReports",
                column: "AgentRunId");

            migrationBuilder.CreateIndex(
                name: "IX_MlExecutionReports_DatasetId",
                table: "MlExecutionReports",
                column: "DatasetId");

            migrationBuilder.CreateIndex(
                name: "IX_MlExecutionReports_ExperimentId",
                table: "MlExecutionReports",
                column: "ExperimentId");

            migrationBuilder.CreateIndex(
                name: "IX_MlExecutionReports_LangfuseTraceId",
                table: "MlExecutionReports",
                column: "LangfuseTraceId");

            migrationBuilder.CreateIndex(
                name: "IX_MlExecutionReports_OwnerId_CreatedAt",
                table: "MlExecutionReports",
                columns: new[] { "OwnerId", "CreatedAt" });

            migrationBuilder.CreateIndex(
                name: "IX_MlExecutionReports_OwnerId_ServiceType_ExecutionId",
                table: "MlExecutionReports",
                columns: new[] { "OwnerId", "ServiceType", "ExecutionId" },
                unique: true);

            migrationBuilder.CreateIndex(
                name: "IX_MlExecutionReports_PendingGeneration_LeaseExpiresAt_NextRet~",
                table: "MlExecutionReports",
                columns: new[] { "PendingGeneration", "LeaseExpiresAt", "NextRetryAt" });

            migrationBuilder.CreateIndex(
                name: "IX_MlExecutionReports_ProcessingJobId",
                table: "MlExecutionReports",
                column: "ProcessingJobId");

            migrationBuilder.CreateIndex(
                name: "IX_MlExecutionReports_Status",
                table: "MlExecutionReports",
                column: "Status");
        }

        /// <inheritdoc />
        protected override void Down(MigrationBuilder migrationBuilder)
        {
            migrationBuilder.DropTable(
                name: "MlExecutionReports");

            migrationBuilder.DropColumn(
                name: "LangfuseSessionId",
                table: "Experiments");

            migrationBuilder.DropColumn(
                name: "LangfuseTraceId",
                table: "Experiments");

            migrationBuilder.DropColumn(
                name: "LangfuseSessionId",
                table: "AgentRuns");

            migrationBuilder.DropColumn(
                name: "LangfuseTraceId",
                table: "AgentRuns");
        }
    }
}
