program nested_generics_type_decl_only_12;

{$mode unleashed}

// a generic type declared inside a generic class survives the
// specialization of the outer class, also when it is never specialized itself

type
  TBase<T> = class
    value: T;
  end;

  TOuter<T> = class
  type
    TNode<K> = class(TBase<T>)
      key: K;
    end;
    TSlot<K> = record
      key: K;
      value: T;
    end;
  end;

  TWrap<T> = class
  type
    TInner = TOuter<T>;
  end;

  TIntOuter = TOuter<integer>;
  TStrWrap = TWrap<string>;

begin
  var o := TIntOuter.Create;
  var w := TStrWrap.Create;
  w.Free;
  o.Free;
end.
