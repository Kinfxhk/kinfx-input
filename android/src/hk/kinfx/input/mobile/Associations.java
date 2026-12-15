package hk.kinfx.input.mobile;
import java.io.*;
import java.util.*;
final class Associations {
    private final Map<Integer,List<String>> table = new HashMap<>();
    static Associations load(InputStream input) throws IOException {
        Associations a = new Associations();
        BufferedReader reader = new BufferedReader(new InputStreamReader(input,"UTF-8"));
        String row;
        while ((row=reader.readLine())!=null) {
            int p=row.indexOf('\t'),end=row.lastIndexOf('\t');
            if (p<1 || end<=p+1) continue;
            int code=0;
            for(int i=p+1;i<end;i++) code=(code<<4)+(row.charAt(i)-'a');
            a.table.computeIfAbsent(code,k->new ArrayList<>()).add(row.substring(0,p));
        }
        return a;
    }
    List<String> lookup(String s) {
        return s.isEmpty()?Collections.emptyList():table.getOrDefault(s.codePointBefore(s.length()),Collections.emptyList());
    }
    static int nearest(int index,int count) {return index<0 || index>=9 ? -1 : Math.min(index,count-1);}
}
