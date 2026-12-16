package hk.kinfx.input.mobile;
import java.io.*;
import java.nio.file.*;
import java.util.*;
public final class AssociationTest {
 public static void main(String[] args)throws Exception {
  Path file=Paths.get("../engine/rime/kinfx_assoc.dict.yaml");
  QuickImeEngine q;
  try(InputStream data=Files.newInputStream(file.resolveSibling("kinfx_quick.dict.yaml"))){q=new QuickImeEngine(QuickDictionary.load(data));}
  try(InputStream data=Files.newInputStream(file)){q.setAssociations(Associations.load(data));}
  q.onStartInput(1); q.onLetterKey('v');q.onLetterKey('d');assert q.pickSlot(0).commitText.equals("好");
  assert q.suggesting() && q.pageCount()==6 && q.getCandidates().get(0).equals("似");
  q.onSpaceKey();assert q.pickSlot(0).commitText.equals("睇");assert q.idle();
  q.onLetterKey('v');q.onLetterKey('d');q.pickSlot(0);q.onLetterKey('v');assert !q.suggesting() && q.getRawComposing().equals("v");
  q.onLetterKey('d');q.pickSlot(0);q.onBackspaceKey();assert q.idle();
  Map<Integer,List<String>> ref=new HashMap<>();int count=0;
  for(String line:Files.readAllLines(file)) {String[] p=line.split("\t");if(p.length!=3)continue;int code=0;for(char c:p[1].toCharArray())code=code*16+c-'a';ref.computeIfAbsent(code,x->new ArrayList<>()).add(p[0]);count++;}
  try(InputStream data=Files.newInputStream(file)){Associations a=Associations.load(data);for(Integer code:ref.keySet())assert a.lookup(new String(Character.toChars(code))).equals(ref.get(code));}
  assert count==137999 && ref.size()==6727;
  assert java.util.Arrays.equals(KeyboardLayout.THEME_ORDER,new int[]{0,4,5,1,2,3,6,7,8});
  for(int h:new int[]{36,44,154})for(int gap:new int[]{4,14}){
   int off=KeyboardLayout.height(false,h,gap,6),on=KeyboardLayout.height(true,h,gap,6);
   assert on-off==h+gap;
   for(int i=0;i<4;i++)assert off-i*(h+gap)==on-(i+1)*(h+gap);
  }
  for(boolean left:new boolean[]{false,true}) for(int i=0;i<9;i++) {
    int expected=i==(left?1:7)?1:i==(left?0:8)?2:0;
    assert KeyboardLayout.control(true,false,i,left)==expected;
    assert KeyboardLayout.control(false,false,i,left)==0;
    assert KeyboardLayout.control(true,true,i,left)==0;
  }
  assert !KeyboardLayout.tap(true,0,0,9) && KeyboardLayout.tap(false,18,12,30) && !KeyboardLayout.tap(false,30,0,30);
  assert Associations.nearest(8,3)==-1 && Associations.nearest(2,9)==2 && Associations.nearest(1,0)==-1;
  System.out.println("Association parity: "+ref.size()+" keys / "+count+" ordered suffixes, paging, reset and hit tests passed");
 }
}
