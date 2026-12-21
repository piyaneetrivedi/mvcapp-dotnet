using ContosoUniversity.DAL;
using System.Data.Entity;
using System.Text.RegularExpressions;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.StaticFiles;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;

var builder = WebApplication.CreateBuilder(args);

builder.Services.AddControllersWithViews();
builder.Services.AddHealthChecks();

Database.SetInitializer<SchoolContext>(new SchoolInitializer());

builder.Services.AddScoped(
    sp => new SchoolContext(builder.Configuration.GetConnectionString("SchoolDB")));

var app = builder.Build();

if (!app.Environment.IsDevelopment())
{
    app.UseExceptionHandler("/Home/Error");
    app.UseHsts();
}

app.UseStaticFiles(new StaticFileOptions
{
    OnPrepareResponse = ctx =>
    {
        // Fingerprinted/hashed assets — cache indefinitely
        if (Regex.IsMatch(ctx.File.Name, @"\.[a-f0-9]{8,}\."))
        {
            ctx.Context.Response.Headers["Cache-Control"] = "public, max-age=31536000, immutable";
        }
        // Non-fingerprinted assets — cache for 1 day with revalidation
        else
        {
            ctx.Context.Response.Headers["Cache-Control"] = "public, max-age=86400, must-revalidate";
            ctx.Context.Response.Headers["Vary"] = "Accept-Encoding";
        }
    }
});

app.MapHealthChecks("/health");

app.MapControllerRoute(
    name: "Default",
    pattern: "{controller=Home}/{action=Index}/{id?}");

app.Run();
