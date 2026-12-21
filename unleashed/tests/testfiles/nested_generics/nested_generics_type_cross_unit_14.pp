{ %PRECOMPILE=unested_generics_type_cross_unit_14.pas }
program nested_generics_type_cross_unit_14;

{$mode unleashed}

uses unested_generics_type_cross_unit_14;

// a generic type nested in a generic class is specialized from another unit,
// through a specialization made in the declaring unit and through a new one

begin
  var a := TIntOuter.TNode<string>.Create;
  a.assign('foo', 5);
  if a.describe <> 'foo=5:kdBar' then halt(1);
  if a.pair.value <> 5 then halt(2);

  var b := TCharNode.Create;
  b.assign('c', 6);
  if b.describe <> 'c=6:kdBar' then halt(3);

  var c := TOuter<byte>.TNode<word>.Create;
  c.assign(1000, 200);
  if c.describe <> '1000=200:kdBar' then halt(4);
  if c.pair.key <> 1000 then halt(5);

  c.Free;
  b.Free;
  a.Free;
end.
