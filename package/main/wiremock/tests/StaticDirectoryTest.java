import com.github.tomakehurst.wiremock.standalone.WireMockServerRunner;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Duration;

class StaticDirectoryTest {
  public static void main(String[] args) throws Exception {
    Path root = Path.of(args[0]);
    String index = "{\"key\":\"index page value\"}";
    write(root, "__files/index.json", index);
    write(root, "__files/json/wire & mock directory/index.json", index);
    write(root, "__files/json/wire & mock directory/index.html", "lower priority index");
    write(root, "__files/simple/index.json", index);
    write(root, "__files/no-index/file.txt", "ordinary file");
    write(root, "outside/index.json", "outside static root");
    Files.createSymbolicLink(root.resolve("__files/alias"), root.resolve("outside"));
    write(
        root,
        "mappings/static-directory-override.json",
        """
        {"request":{"method":"GET","url":"/json/wire%20&%20mock%20directory?stub"},
         "response":{"status":201,"body":"stub wins"}}
        """);
    write(
        root,
        "mappings/content-type.json",
        """
        {"request":{"method":"POST","url":"/content-type",
                    "headers":{"Content-Type":{"equalTo":"application/json; charset=utf-8"}}},
         "response":{"status":200,"body":"content type matched"}}
        """);
    write(
        root,
        "mappings/content-type-unnormalised.json",
        """
        {"request":{"method":"POST","url":"/content-type-unnormalised",
                    "headers":{"Content-Type":{"equalTo":"application/json; charset=UTF-8"}}},
         "response":{"status":200,"body":"unexpected unnormalised match"}}
        """);

    WireMockServerRunner server = new WireMockServerRunner();
    server.run("--bind-address", "127.0.0.1", "--port", "0", "--root-dir", root.toString());
    try {
      HttpClient client =
          HttpClient.newBuilder()
              .followRedirects(HttpClient.Redirect.NEVER)
              .connectTimeout(Duration.ofSeconds(5))
              .build();
      URI base = URI.create("http://127.0.0.1:" + server.port());
      String directory = "/json/wire%20&%20mock%20directory";
      check(client, base, directory, 200, index);
      check(client, base, directory + "/", 200, index);
      check(client, base, directory + "?key=value", 200, index);
      check(client, base, directory + "?stub", 201, "stub wins");
      check(client, base, "/__files/simple", 200, index);
      check(client, base, "/__files", 200, index);
      check(client, base, "/__files/", 200, index);
      check(client, base, "/", 200, index);
      check(client, base, "/no-index/file.txt", 200, "ordinary file");
      check(client, base, "/no-index", 403, null);
      check(client, base, "/missing", 404, null);
      check(client, base, "/alias", 404, null);
      System.out.println("Static directory compatibility checks passed");
      checkContentType(client, base, "/content-type", 200, "content type matched");
      checkContentType(client, base, "/content-type-unnormalised", 404, null);
      System.out.println("Content-Type charset matching checks passed");
    } finally {
      server.stop();
    }
  }

  private static void write(Path root, String path, String content) throws Exception {
    Path file = root.resolve(path);
    Files.createDirectories(file.getParent());
    Files.writeString(file, content);
  }

  private static void check(
      HttpClient client, URI base, String path, int expectedStatus, String expectedBody)
      throws Exception {
    var request = HttpRequest.newBuilder(base.resolve(path)).timeout(Duration.ofSeconds(5)).build();
    check(client, request, expectedStatus, expectedBody);
  }

  private static void checkContentType(
      HttpClient client, URI base, String path, int expectedStatus, String expectedBody)
      throws Exception {
    var request =
        HttpRequest.newBuilder(base.resolve(path))
            .timeout(Duration.ofSeconds(5))
            .version(HttpClient.Version.HTTP_1_1)
            .header("Content-Type", "application/json; charset=UTF-8")
            .POST(HttpRequest.BodyPublishers.ofString("{}"))
            .build();
    check(client, request, expectedStatus, expectedBody);
  }

  private static void check(
      HttpClient client, HttpRequest request, int expectedStatus, String expectedBody)
      throws Exception {
    var response = client.send(request, HttpResponse.BodyHandlers.ofString());
    if (response.statusCode() != expectedStatus
        || response.headers().firstValue("location").isPresent()
        || (expectedBody != null && !response.body().equals(expectedBody))) {
      throw new AssertionError(
          "%s: expected %d and no redirect, got %d (Location: %s), body: %s"
              .formatted(
                  request.uri(),
                  expectedStatus,
                  response.statusCode(),
                  response.headers().firstValue("location"),
                  response.body()));
    }
  }
}
