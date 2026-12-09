package app.vvhisper.keyboard;

import java.util.*;

/** Same bounded offline policy as iOS EnglishAutocorrection. */
final class EnglishAutocorrection {
    private static final Map<String,String> FIXES = Map.ofEntries(
        Map.entry("whats","what's"),Map.entry("thats","that's"),Map.entry("dont","don't"),Map.entry("isnt","isn't"),Map.entry("didnt","didn't"),
        Map.entry("doesnt","doesn't"),Map.entry("havent","haven't"),Map.entry("hasnt","hasn't"),Map.entry("couldnt","couldn't"),Map.entry("shouldnt","shouldn't"),
        Map.entry("wouldnt","wouldn't"),Map.entry("youre","you're"),Map.entry("ive","I've"),Map.entry("im","I'm"),Map.entry("teh","the"),Map.entry("adn","and"),
        Map.entry("thier","their"),Map.entry("recieve","receive"),Map.entry("becuase","because"),Map.entry("definately","definitely"));
    static String replacement(String word,String prefix,Map<String,Integer> words) {
        String lower=word.toLowerCase(Locale.ROOT);
        if(!word.matches("[a-z]{2,32}|[A-Z][a-z]{1,31}"))return null;
        String preceding=prefix.replaceAll("[ \\t]+$","");
        if(preceding.substring(Math.max(0,preceding.length()-32)).chars().anyMatch(c->c>127))return null;
        boolean sentenceStart=preceding.isEmpty() || ".!?\n".indexOf(preceding.charAt(preceding.length()-1))>=0;
        if(!word.equals(lower) && !sentenceStart)return null;
        String best=FIXES.get(lower);
        if(best==null) {
            if(lower.length()<4 || words.containsKey(lower))return null;
            Set<String> candidates=new HashSet<>();
            for(int i=0;i<lower.length();i++) {
                add(lower.substring(0,i)+lower.substring(i+1),words,candidates);
                if(i+1<lower.length())add(lower.substring(0,i)+lower.charAt(i+1)+lower.charAt(i)+lower.substring(i+2),words,candidates);
                for(char c='a';c<='z';c++)if(neighbors(lower.charAt(i),c))add(lower.substring(0,i)+c+lower.substring(i+1),words,candidates);
            }
            for(int i=0;i<=lower.length();i++)for(char c='a';c<='z';c++)add(lower.substring(0,i)+c+lower.substring(i),words,candidates);
            List<String> ranked=new ArrayList<>(candidates);ranked.sort((a,b)->Integer.compare(words.get(b),words.get(a)));
            if(ranked.isEmpty() || ranked.size()>1 && words.get(ranked.get(0))<4L*words.get(ranked.get(1)))return null;
            best=ranked.get(0);
        }
        return Character.isUpperCase(word.charAt(0)) ? Character.toUpperCase(best.charAt(0))+best.substring(1) : best;
    }
    private static void add(String word,Map<String,Integer> words,Set<String> candidates) {if(words.getOrDefault(word,0)>=2000)candidates.add(word);}
    private static double[] point(char c) {
        String[] rows={"qwertyuiop","asdfghjkl","zxcvbnm"};double[] offset={0,.25,.75};
        for(int row=0;row<3;row++){int i=rows[row].indexOf(c);if(i>=0)return new double[]{i+offset[row],row};}return new double[]{-100,-100};
    }
    private static boolean neighbors(char a,char b) {if(a==b)return false;double[] p=point(a),q=point(b);return Math.abs(p[1]-q[1])<=1 && Math.abs(p[0]-q[0])<=1;}
}
