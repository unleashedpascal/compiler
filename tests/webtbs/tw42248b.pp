program tw42248b;

{$mode objfpc}{$H+}
{$modeswitch anonymousfunctions}
{$modeswitch functionreferences}
{$modeswitch advancedrecords}

{ a function reference as the element type of an array inside a generic }

type
  generic tbox<T> = record
    makers: array of reference to function: T;
    cells: array[0..1, 0..2] of reference to function(const v: T): T;
    function make(i: longint): T;
  end;
  tintbox = specialize tbox<longint>;
  tstrbox = specialize tbox<string>;

function tbox.make(i: longint): T;
begin
  result:=makers[i]();
end;

var
  ib: tintbox;
  sb: tstrbox;
begin
  setlength(ib.makers,1);
  ib.makers[0]:=function: longint begin result:=42; end;
  if ib.make(0)<>42 then
    halt(1);
  setlength(sb.makers,2);
  sb.makers[1]:=function: string begin result:='text'; end;
  if sb.make(1)<>'text' then
    halt(2);
  sb.cells[1,2]:=function(const v: string): string begin result:=v+v; end;
  if (sb.cells[1,2]('ab')<>'abab') or assigned(sb.cells[0,0]) then
    halt(3);
  writeln('ok');
end.
