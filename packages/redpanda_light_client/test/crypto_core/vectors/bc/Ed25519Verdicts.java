import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.HexFormat;
import java.util.List;
import java.util.Map;
import java.util.TreeMap;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import org.bouncycastle.crypto.params.Ed25519PublicKeyParameters;
import org.bouncycastle.crypto.signers.Ed25519Signer;

/**
 * Adds Bouncy Castle's verdict to the cases of gen_ed25519_verify_cases.py, through the two classes
 * the node verifies with, and prints the count per kind and verdict.
 *
 * <p>Usage: {@code java -cp bcprov-jdk18on-1.85.jar Ed25519Verdicts.java <cases.json> <out.json>}
 */
public class Ed25519Verdicts {
  private static final Pattern CASE =
      Pattern.compile(
          "\\{\"kind\":\"([^\"]*)\",\"pk\":\"(\\w*)\",\"msg\":\"(\\w*)\",\"sig\":\"(\\w*)\"(\\},?)");

  public static void main(String[] args) throws Exception {
    HexFormat hex = HexFormat.of();
    List<String> out = new ArrayList<>();
    Map<String, int[]> counts = new TreeMap<>();
    for (String line : Files.readAllLines(Path.of(args[0]), StandardCharsets.UTF_8)) {
      Matcher m = CASE.matcher(line);
      if (!m.matches()) {
        out.add(line);
        continue;
      }
      boolean valid =
          verify(hex.parseHex(m.group(2)), hex.parseHex(m.group(3)), hex.parseHex(m.group(4)));
      counts.computeIfAbsent(m.group(1), k -> new int[2])[valid ? 0 : 1]++;
      out.add(line.substring(0, m.start(5)) + ",\"valid\":" + valid + m.group(5));
    }
    Files.writeString(Path.of(args[1]), String.join("\n", out) + "\n", StandardCharsets.UTF_8);
    counts.forEach((kind, n) -> System.out.println(kind + ": " + n[0] + " valid, " + n[1] + " not"));
  }

  private static boolean verify(byte[] publicKey, byte[] message, byte[] signature) {
    try {
      Ed25519Signer signer = new Ed25519Signer();
      signer.init(false, new Ed25519PublicKeyParameters(publicKey, 0));
      signer.update(message, 0, message.length);
      return signer.verifySignature(signature);
    } catch (RuntimeException e) {
      return false;
    }
  }
}
