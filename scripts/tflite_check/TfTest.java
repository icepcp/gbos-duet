import java.io.*; import java.lang.reflect.*; import java.nio.*; import java.nio.channels.*; import java.util.*;
// TfTest <libtensorflowlite_jni.so path> <model.tflite>: loads the library, then runs the model through the
// TFLite Java classes on the classpath (SystemUITitan.apk's own), the way SystemUI's back-gesture classifier does.
public class TfTest {
  public static void main(String[] a) throws Throwable {
    ClassLoader cl = TfTest.class.getClassLoader();
    if (a[0].startsWith("apk=")) {   // as SystemUI: a class loader for the APK, its libraries inside the APK
      String apk = a[0].substring(4);
      cl = (ClassLoader) Class.forName("dalvik.system.PathClassLoader").getConstructor(String.class, String.class, ClassLoader.class)
          .newInstance(apk, apk + "!/lib/arm64-v8a", cl);
      System.out.println("class loader for " + apk + " (TFLite loads its own library)");
    } else { System.load(a[0]); System.out.println("loaded " + a[0]); }
    File f = new File(a[1]); MappedByteBuffer m;
    try (FileInputStream in = new FileInputStream(f)) { m = in.getChannel().map(FileChannel.MapMode.READ_ONLY, 0, f.length()); }
    Class<?> c = Class.forName("org.tensorflow.lite.Interpreter", true, cl);
    Object it = c.getConstructor(ByteBuffer.class).newInstance(m); System.out.println("interpreter created");
    Method run = c.getMethod("runForMultipleInputsOutputs", Object[].class, Map.class);
    long[][] qs = {{1280, 5, 1, 400, 0}, {1280, 1275, 2, 400, 0}, {1280, 40, 1, 100, 7}};
    for (long[] q : qs) {
      Object[] in = new Object[5]; for (int i = 0; i < 5; i++) in[i] = new long[]{q[i]};
      float[][] out = new float[1][1]; Map<Integer, Object> om = new HashMap<>(); om.put(0, out);
      run.invoke(it, in, om); System.out.println("predict " + Arrays.toString(q) + " -> " + out[0][0]);
    }
    c.getMethod("close").invoke(it); System.out.println("TFLITE OK");
  }
}
