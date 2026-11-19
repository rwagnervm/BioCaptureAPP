 package ai.tech5.finger.utils;

 public class Finger
 {
   public int pos;
   public int nistQuality = 0;

     /** NFIQ2 (0..100); -1 quando não calculado. */
    public int nist2Quality = -1;
   public int quality = 0;
   public int minutiaesNumber = 0;
   public ImageType primaryImageType;
   public ImageType displayImageType;
   public byte[] primaryImage;

   public byte[] displayImage;



 }


