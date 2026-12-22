import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.util.Arrays;
import java.util.HexFormat;
import java.util.List;

/**
 * Prints which JNI objects of nessie-gc.jar this JVM loads, one key=value per line.
 *
 * <p>snappy round-trips a buffer through org.xerial.snappy and reports the sha256 of the object
 * mapped into this process (read back through /proc/self/maps). The other keys report each native
 * consumer's own availability check, or "absent" when the jar does not carry the class.
 */
public class NativeProbe {
  public static void main(String[] args) throws Exception {
    byte[] input = new byte[1 << 16];
    for (int i = 0; i < input.length; i++) {
      input[i] = (byte) (i % 251);
    }
    byte[] output =
        org.xerial.snappy.Snappy.uncompress(org.xerial.snappy.Snappy.compress(input));
    System.out.println("snappy.roundtrip=" + Arrays.equals(input, output));
    System.out.println("snappy.native=" + org.xerial.snappy.Snappy.getNativeLibraryVersion());
    List<String> mapped =
        Files.readAllLines(Path.of("/proc/self/maps")).stream()
            .map(line -> line.trim().split("\\s+"))
            .filter(fields -> fields.length > 5 && fields[5].contains("snappy"))
            .map(fields -> fields[5])
            .distinct()
            .toList();
    System.out.println("snappy.mapped=" + mapped.size());
    for (String lib : mapped) {
      byte[] digest = MessageDigest.getInstance("SHA-256").digest(Files.readAllBytes(Path.of(lib)));
      System.out.println("snappy.sha256=" + HexFormat.of().formatHex(digest));
    }
    report("epoll", "io.netty.channel.epoll.Epoll", "isAvailable");
    report("grpc.epoll", "io.grpc.netty.shaded.io.netty.channel.epoll.Epoll", "isAvailable");
    report("grpc.openssl", "io.grpc.netty.shaded.io.netty.handler.ssl.OpenSsl", "isAvailable");
    report("conscrypt", "org.conscrypt.Conscrypt", "isAvailable");
    try {
      Class.forName("com.sun.jna.Native");
      System.out.println("jna=loaded");
    } catch (ClassNotFoundException e) {
      System.out.println("jna=absent");
    } catch (Throwable t) {
      System.out.println("jna=unavailable " + t);
    }
    List<String> glibc =
        Files.readAllLines(Path.of("/proc/self/maps")).stream()
            .map(line -> line.trim().split("\\s+"))
            .filter(fields -> fields.length > 5)
            .map(fields -> fields[5])
            .filter(
                lib ->
                    lib.contains("netty")
                        || lib.contains("conscrypt")
                        || lib.contains("jnidispatch")
                        || lib.contains("agrona")
                        || lib.contains("wfssl"))
            .distinct()
            .toList();
    System.out.println("other.mapped=" + glibc);
  }

  private static void report(String key, String className, String method) {
    try {
      Object value = Class.forName(className).getMethod(method).invoke(null);
      System.out.println(key + "=" + value);
    } catch (ClassNotFoundException e) {
      System.out.println(key + "=absent");
    } catch (Throwable t) {
      System.out.println(key + "=error " + t);
    }
  }
}
