package app.smartcarconnect.b00syntheticpair;
import com.google.zxing.*;
import com.google.zxing.common.*;
import com.google.zxing.qrcode.*;
import java.awt.image.BufferedImage;
import java.nio.file.*;
import javax.imageio.ImageIO;
import java.io.*;
public final class PilotQrDisplay {
 public static void main(String[] args)throws Exception{
  boolean self=args.length==1&&args[0].equals("--self-test");
  if(!self&&args.length!=1)throw new IOException("path required");
  String clear=self?"SCC-B00-PAIR-1\nhttps://fixture.trycloudflare.com\n"+"0".repeat(64):new String(System.in.readNBytes(181),java.nio.charset.StandardCharsets.UTF_8);
  if(PilotPair.parse(clear)==null)throw new IOException("invalid pairing");
  BitMatrix bits=new QRCodeWriter().encode(clear,BarcodeFormat.QR_CODE,640,640);
  BufferedImage img=new BufferedImage(640,640,BufferedImage.TYPE_INT_RGB);
  for(int y=0;y<640;y++)for(int x=0;x<640;x++)img.setRGB(x,y,bits.get(x,y)?0xff000000:0xffffffff);
  int[] rgb=img.getRGB(0,0,640,640,null,0,640);
  Result result=new QRCodeReader().decode(new BinaryBitmap(new HybridBinarizer(new RGBLuminanceSource(640,640,rgb))));
  if(!clear.equals(result.getText()))throw new IOException("QR roundtrip");
  if(self){if(PilotPair.parse(clear+"\nextra")!=null||PilotPair.parse(clear.replace("https:","http:"))!=null)throw new IOException("reject failed");System.out.println("B00 QR CONTRACT AND PIXEL ROUNDTRIP PASS");return;}
  try(OutputStream out=Files.newOutputStream(Path.of(args[0]),StandardOpenOption.CREATE_NEW,StandardOpenOption.WRITE)){if(!ImageIO.write(img,"png",out))throw new IOException("PNG writer unavailable");}
 }
}
