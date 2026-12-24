program array_equality_operand_evaluated_once_01;

{$mode unleashed}

type
  TNumbers = array of integer;
  TTriple = array[0..2] of integer;

var
  calls: integer;

function make(count: integer): TNumbers;
begin
  inc(calls);
  setlength(result, count);
  for var i := 0 to count-1 do result[i] := i;
end;

function makeStatic: TTriple;
begin
  inc(calls);
  result[0] := 0;
  result[1] := 1;
  result[2] := 2;
end;

begin
  var a := make(100);

  calls := 0;
  if make(100) <> make(100) then halt(1);
  if calls <> 2 then halt(2);

  calls := 0;
  if a <> make(100) then halt(3);
  if calls <> 1 then halt(4);

  calls := 0;
  if make(100) = make(99) then halt(5);
  if calls <> 2 then halt(6);

  calls := 0;
  if make(3) <> [0, 1, 2] then halt(7);
  if calls <> 1 then halt(8);

  calls := 0;
  if [0, 1, 2] <> make(3) then halt(9);
  if calls <> 1 then halt(10);

  calls := 0;
  if makeStatic <> make(3) then halt(11);
  if calls <> 2 then halt(12);

  calls := 0;
  if makeStatic() <> makeStatic() then halt(13);
  if calls <> 2 then halt(14);

  writeln('ok');
end.
