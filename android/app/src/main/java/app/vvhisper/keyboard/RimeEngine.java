package app.vvhisper.keyboard;

import android.content.Context;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.security.MessageDigest;
import java.util.*;

/** Same Rime release, schema, compiled tables and typo data as iOS. Local only. */
final class RimeEngine {
    static { System.loadLibrary("vvhisper_rime"); }
    private long session, correction;
    private String input = "", preedit = "";
    private List<String> nativeWords = List.of();
    private List<String> correctionWords = List.of();
    private PinyinRepair repair;
    private static synchronized native long create(String shared, String user);
    private static synchronized native byte[][] query(long session, String input, int limit);
    private static synchronized native byte[][] select(long session, String input, int index);
    private static synchronized native void clear(long session);
    private static synchronized native void destroy(long session);
    private static String text(byte[] bytes) { return new String(bytes, StandardCharsets.UTF_8); }

    synchronized void open(Context context) throws Exception {
        byte[] manifest;
        try(InputStream in=context.getAssets().open("Rime/assets-manifest.json")) { manifest=readAll(in); }
        byte[] digest=MessageDigest.getInstance("SHA-256").digest(manifest);
        StringBuilder id=new StringBuilder(); for(byte b:digest) id.append(String.format(Locale.ROOT,"%02x",b));
        File root=new File(context.getNoBackupFilesDir(),"rime-"+id);
        File stamp=new File(root,"ready");
        if(!stamp.exists()) {
            copy(context,"Rime",root);
            Files.write(stamp.toPath(),manifest);
        }
        File user=new File(root,"user");
        if(!user.isDirectory() && !user.mkdirs()) throw new IOException("Rime storage unavailable");
        repair=new PinyinRepair(new File(root,"PinyinSyllables.txt"),new File(root,"PinyinTypo.bin"));
        session=create(root.getPath(),user.getPath());
        correction=create(root.getPath(),user.getPath());
        if(session==0 || correction==0) { close(); throw new IOException("Rime unavailable"); }
    }
    private static void copyStream(InputStream in, OutputStream out) throws IOException {
        byte[] buffer=new byte[65536]; for(int n;(n=in.read(buffer))!=-1;) out.write(buffer,0,n);
    }
    private static byte[] readAll(InputStream in) throws IOException {
        ByteArrayOutputStream out=new ByteArrayOutputStream(); copyStream(in,out); return out.toByteArray();
    }
    synchronized List<String> more() {
        if(session==0 || input.isEmpty()) return List.of();
        byte[][] data=query(session,input,256);
        ArrayList<String> words=new ArrayList<>();
        for(int i=1;i<data.length;i++) words.add(text(data[i]));
        nativeWords=words; return words;
    }
    private static void copy(Context context,String path,File output) throws IOException {
        String[] children=context.getAssets().list(path);
        if(children!=null && children.length>0) {
            if(!output.isDirectory() && !output.mkdirs()) throw new IOException("Rime storage unavailable");
            for(String child:children) copy(context,path+"/"+child,new File(output,child));
        } else {
            try(InputStream in=context.getAssets().open(path); OutputStream out=new FileOutputStream(output)) { copyStream(in,out); }
        }
    }
    synchronized List<String> lookup(String spelling) {
        if(session==0) return List.of(spelling);
        input=spelling;
        byte[][] data=query(session,spelling,8);
        preedit=text(data[0]);
        ArrayList<String> nativeList=new ArrayList<>();
        for(int i=1;i<data.length;i++) nativeList.add(text(data[i]));
        nativeWords=nativeList;
        List<String> fixes=validated(repair.oneSlip(spelling),false,Long.MAX_VALUE);
        // An invalid initial must not hide the rest of a sentence. Keep
        // unmatched letters and require a full Chinese commit for the suffix.
        if (nativeList.isEmpty() && fixes.isEmpty() && spelling.length() >= 16) {
            int start = 0;
            while (start < spelling.length() && "iuv".indexOf(spelling.charAt(start)) >= 0) start++;
            if (start > 0 && start < spelling.length()) {
                String prefix = spelling.substring(0,start);
                fixes = validated(List.of(spelling.substring(start)),false,Long.MAX_VALUE);
                fixes.replaceAll(word -> prefix + word);
            }
        }
        correctionWords=fixes;
        long deadline=System.nanoTime()+60_000_000L;
        List<String> guesses=validated(repair.search(spelling),true,deadline);
        LinkedHashSet<String> result=new LinkedHashSet<>(fixes);
        if(!nativeList.isEmpty()) result.add(nativeList.get(0));
        else if(fixes.isEmpty()) result.add(spelling);
        for(String word:guesses) if(!nativeList.contains(word)) result.add(word);
        result.addAll(nativeList);
        return new ArrayList<>(result);
    }
    private List<String> validated(List<String> spellings,boolean two,long deadline) {
        ArrayList<String> result=new ArrayList<>();
        for(String spelling:spellings) for(int i=0;i<(two?2:1);i++) {
            if(System.nanoTime()>=deadline) { clear(correction); return List.of(); }
            clear(correction);
            byte[][] value=select(correction,spelling,i);
            String word=text(value[0]);
            if(text(value[1]).isEmpty() && word.codePointCount(0,word.length())>=2
                    && word.codePoints().noneMatch(c->c<128) && !result.contains(word) && (!two || !correctionWords.contains(word))) result.add(word);
            if(result.size()==3) { clear(correction); return result; }
        }
        clear(correction); return result;
    }
    synchronized List<String> nativeCandidates() { return new ArrayList<>(nativeWords); }
    synchronized String preedit() { return preedit; }
    record Selection(String committed,String remaining,String preedit) {}
    synchronized Selection choose(String spelling,String word) {
        if(session!=0 && input.equals(spelling) && !correctionWords.contains(word) && nativeWords.contains(word)) {
            byte[][] result=select(session,spelling,nativeWords.indexOf(word));
            input=text(result[1]); preedit=text(result[2]);
            return new Selection(text(result[0]),input,preedit);
        }
        reset(); return new Selection(word,"","");
    }
    synchronized void reset() {
        if(session!=0) clear(session);
        input=""; preedit=""; nativeWords=List.of(); correctionWords=List.of();
    }
    synchronized void close() {
        if(session!=0) destroy(session);
        if(correction!=0) destroy(correction);
        session=correction=0;
    }
}
