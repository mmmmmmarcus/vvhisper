package app.vvhisper.keyboard;

import java.io.*;
import java.nio.*;
import java.nio.file.Files;
import java.util.*;

/** Port of iOS PinyinSpelling, PinyinTypo and PinyinTypoIndex; same budgets/order. */
final class PinyinRepair {
    private static final String[] NEIGHBORS={"qwsz","vghn","xdfv","erfsxc","wrsd","rtgdvc","tyfhvb","yugjbn","uojk","uihknm","iojlm","opk","njk","bhjm","ipkl","ol","wa","etdf","wedax","ryfg","yihj","cfgb","qeas","zsdc","tugh","asx"};
    private final Set<String> syllables;
    private final ByteBuffer nodes;
    PinyinRepair(File syllables,File index) throws IOException {
        this.syllables=new HashSet<>(Arrays.asList(new String(Files.readAllBytes(syllables.toPath()),java.nio.charset.StandardCharsets.UTF_8).trim().split("\\s+")));
        byte[] bytes=Files.readAllBytes(index.toPath());
        if(bytes.length<32 || bytes.length>8_000_016 || !new String(bytes,0,8,java.nio.charset.StandardCharsets.US_ASCII).equals("VVTYPO01")) throw new IOException("Invalid typo index");
        nodes=ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN);
        int count=nodes.getInt(8),spellings=nodes.getInt(12);
        if(count<1 || count>500000 || spellings<1 || spellings>80000 || bytes.length!=16+count*16) throw new IOException("Invalid typo index");
        for(int i=0;i<count;i++) {
            int first=first(i),children=children(i),letter=letter(i);
            if(first<=i || (long)first+children>count || children>26 || maximum(i)<weight(i) || (i==0 ? letter!=0 : letter<97 || letter>122)) throw new IOException("Invalid typo node");
        }
    }
    private int first(int i) { return nodes.getInt(16+i*16); }
    private long weight(int i) { return Integer.toUnsignedLong(nodes.getInt(20+i*16)); }
    private long maximum(int i) { return Integer.toUnsignedLong(nodes.getInt(24+i*16)); }
    private int children(int i) { return Short.toUnsignedInt(nodes.getShort(28+i*16)); }
    private char letter(int i) { return (char)Byte.toUnsignedInt(nodes.get(30+i*16)); }
    int syllableCount(String word) {
        if(word.isEmpty() || word.length()>64 || !word.matches("[a-z]+")) return 100;
        int[] steps=new int[word.length()+1]; Arrays.fill(steps,100); steps[0]=0;
        for(int start=0;start<word.length();start++) if(steps[start]<100)
            for(int end=start+1;end<=Math.min(word.length(),start+6);end++)
                if(syllables.contains(word.substring(start,end))) steps[end]=Math.min(steps[end],steps[start]+1);
        return steps[word.length()];
    }
    List<String> oneSlip(String input) {
        if(input.length()<4 || input.length()>32 || !input.matches("[a-z]+") || syllableCount(input)<100) return List.of();
        LinkedHashSet<String> seen=new LinkedHashSet<>(); seen.add(input);
        ArrayList<String> result=new ArrayList<>();
        for(int i=0;i<input.length()-1;i++) {
            char[] copy=input.toCharArray(); char c=copy[i]; copy[i]=copy[i+1]; copy[i+1]=c;
            append(new String(copy),seen,result);
        }
        for(int i=1;i<input.length();i++) if(input.charAt(i)==input.charAt(i-1)) append(input.substring(0,i)+input.substring(i+1),seen,result);
        for(int i=0;i<input.length();i++) {
            for(char c:NEIGHBORS[input.charAt(i)-'a'].toCharArray()) append(input.substring(0,i)+c+input.substring(i+1),seen,result);
            if(result.size()==8) break;
        }
        result.sort(Comparator.comparingInt(this::syllableCount));
        return result;
    }
    private void append(String word,Set<String> seen,List<String> result) {
        if(result.size()<8 && seen.add(word) && syllableCount(word)<100) result.add(word);
    }
    private record State(int node,String spelling,int[] row,int[] previous,double score) {}
    private record Repair(String spelling,int cost,long weight) {
        double score() { return rank(cost,weight); }
    }
    private static double rank(int cost,long weight) { return cost-0.35*Math.min(20,Math.log(Math.max(1,weight))/Math.log(2)); }
    private static int substitution(char a,char b) { return a==b?0:NEIGHBORS[a-'a'].indexOf(b)>=0?4:1000; }
    List<String> search(String input) {
        if(input.length()<6 || input.length()>32 || !input.matches("[a-z]+") || syllableCount(input)<100) return List.of();
        int budget=input.length()>=9?12:8,visited=0;
        long deadline=System.nanoTime()+35_000_000L;
        int[] initial=new int[input.length()+1]; for(int i=0;i<initial.length;i++) initial[i]=i*5;
        List<State> frontier=List.of(new State(0,"",initial,initial,0));
        ArrayList<Repair> repairs=new ArrayList<>();
        for(int depth=1;depth<=Math.min(32,input.length()+budget/5);depth++) {
            ArrayList<State> next=new ArrayList<>();
            for(State state:frontier) for(int index=first(state.node);index<first(state.node)+children(state.node);index++) {
                if((visited%64==0 && System.nanoTime()>=deadline) || visited>=16000 || Thread.currentThread().isInterrupted()) return List.of();
                visited++;
                char c=letter(index); int[] row=new int[input.length()+1]; row[0]=depth*5;
                int lower=row[0];
                for(int column=1;column<=input.length();column++) {
                    row[column]=Math.min(Math.min(state.row[column]+5,row[column-1]+5),state.row[column-1]+substitution(input.charAt(column-1),c));
                    if(column>=2 && !state.spelling.isEmpty()) row[column]=Math.min(row[column],state.previous[column-2]+4+substitution(input.charAt(column-2),c)+substitution(input.charAt(column-1),state.spelling.charAt(state.spelling.length()-1)));
                    lower=Math.min(lower,row[column]);
                }
                if(lower>budget) continue;
                String spelling=state.spelling+c;
                if(weight(index)>0 && row[input.length()]>0 && row[input.length()]<=budget) repairs.add(new Repair(spelling,row[input.length()],weight(index)));
                if(children(index)>0) next.add(new State(index,spelling,row,state.row,rank(lower,maximum(index))));
            }
            next.sort(Comparator.comparingDouble(State::score).thenComparingInt(State::node));
            frontier=next.subList(0,Math.min(192,next.size()));
            if(frontier.isEmpty()) break;
        }
        repairs.sort(Comparator.comparingDouble(Repair::score).thenComparing(Repair::spelling));
        ArrayList<String> result=new ArrayList<>();
        for(int i=0;i<Math.min(4,repairs.size());i++) result.add(repairs.get(i).spelling);
        return result;
    }
}
