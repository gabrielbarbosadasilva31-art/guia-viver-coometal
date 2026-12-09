-- Guia Viver Coometal: reforço de segurança

-- 1) Foto só pode ser do nosso próprio armazenamento; categoria só das listadas
update public.ads set foto = null
 where foto is not null and foto !~ '^https://baywxuhjfgblsfyoctwc\.supabase\.co/storage/v1/object/public/fotos/[A-Za-z0-9._-]+\.jpg$';
alter table public.ads drop constraint if exists ads_foto_ok;
alter table public.ads add constraint ads_foto_ok check (foto is null or foto ~ '^https://baywxuhjfgblsfyoctwc\.supabase\.co/storage/v1/object/public/fotos/[A-Za-z0-9._-]+\.jpg$');
update public.ads set categoria = 'casa' where categoria not in ('moveis','eletro','infantil','roupa','casa','lazer','veic','doacao');
alter table public.ads drop constraint if exists ads_cat_ok;
alter table public.ads add constraint ads_cat_ok check (categoria in ('moveis','eletro','infantil','roupa','casa','lazer','veic','doacao'));
alter table public.ads add column if not exists ip_hash text;

-- Links e telefones do condomínio: link só https
alter table public.contatos drop constraint if exists contatos_link_ok;
alter table public.contatos add constraint contatos_link_ok check (tipo <> 'link' or valor ~ '^https://');

-- 2) Limite de anúncios (contra spam): por aparelho/internet, por WhatsApp e no total
create or replace function public.criar_anuncio(d jsonb) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare r ads; ip text; ih text; w text;
begin
  ip := coalesce(split_part(current_setting('request.headers', true)::json->>'x-forwarded-for', ',', 1),
                 current_setting('request.headers', true)::json->>'cf-connecting-ip', 'sem-ip');
  ih := encode(digest(ip || 'coometal', 'sha256'), 'hex');
  w := regexp_replace(coalesce(d->>'whatsapp',''), '\D', '', 'g');
  if (select count(*) from ads where ip_hash = ih and created_at > now() - interval '1 hour') >= 8 then
    raise exception 'limite: muitos anuncios em pouco tempo';
  end if;
  if (select count(*) from ads where whatsapp = w and created_at > now() - interval '1 day') >= 10 then
    raise exception 'limite: muitos anuncios desse whatsapp hoje';
  end if;
  if (select count(*) from ads where created_at > now() - interval '1 hour') >= 120 then
    raise exception 'limite: guia cheio, tenta mais tarde';
  end if;
  insert into ads(titulo, preco, categoria, detalhes, rua, whatsapp, foto, x, y, ip_hash)
  values (trim(d->>'titulo'), coalesce((d->>'preco')::numeric, 0), coalesce(d->>'categoria','casa'),
          nullif(trim(d->>'detalhes'),''), nullif(trim(d->>'rua'),''), w,
          nullif(d->>'foto',''), (d->>'x')::int, (d->>'y')::int, ih)
  returning * into r;
  return jsonb_build_object('id', r.id, 'token', r.token);
end $$;

-- 3) Fotos: no máximo 100 envios por hora no total (contra encher o armazenamento)
create or replace function public.fotos_ultima_hora() returns int
language sql security definer set search_path = storage, public as $$
  select count(*)::int from storage.objects where bucket_id = 'fotos' and created_at > now() - interval '1 hour';
$$;
grant execute on function public.fotos_ultima_hora() to anon, authenticated;
drop policy if exists "fotos envio" on storage.objects;
create policy "fotos envio" on storage.objects for insert to anon, authenticated
  with check (bucket_id = 'fotos' and public.fotos_ultima_hora() < 100);

-- 4) Senha do organizador: bloqueia 15 minutos depois de 8 tentativas erradas
create table if not exists public.admin_tentativas (ts timestamptz not null default now());
alter table public.admin_tentativas enable row level security;

create or replace function public.admin_ok(senha text) returns boolean
language plpgsql security definer set search_path = public, extensions as $$
begin
  if (select count(*) from admin_tentativas where ts > now() - interval '15 minutes') >= 8 then
    return false;
  end if;
  if exists(select 1 from admin_cfg where hash = crypt(coalesce(senha,''), hash)) then
    return true;
  end if;
  insert into admin_tentativas default values;
  delete from admin_tentativas where ts < now() - interval '1 day';
  return false;
end $$;
revoke all on function public.admin_ok(text) from anon, authenticated, public;

-- Senha errada não gera erro (pra tentativa ficar registrada e contar no bloqueio)
create or replace function public.admin_salvar(senha text, tabela text, d jsonb) returns bigint
language plpgsql security definer set search_path = public as $$
declare nid bigint := (d->>'id')::bigint;
begin
  if not admin_ok(senha) then return null; end if;
  if tabela = 'vizinhos' then
    if nid is null then
      insert into vizinhos(nome,cat,descricao,rua,kw,whatsapp,dias,abre,fecha,verificado,destaque,x,y)
      values (d->>'nome',d->>'cat',d->>'descricao',d->>'rua',d->>'kw',d->>'whatsapp',
        array(select jsonb_array_elements_text(d->'dias')::int),(d->>'abre')::int,(d->>'fecha')::int,
        coalesce((d->>'verificado')::boolean,false),coalesce((d->>'destaque')::boolean,false),(d->>'x')::int,(d->>'y')::int)
      returning id into nid;
    else
      update vizinhos set nome=d->>'nome',cat=d->>'cat',descricao=d->>'descricao',rua=d->>'rua',kw=d->>'kw',whatsapp=d->>'whatsapp',
        dias=array(select jsonb_array_elements_text(d->'dias')::int),abre=(d->>'abre')::int,fecha=(d->>'fecha')::int,
        verificado=coalesce((d->>'verificado')::boolean,false),destaque=coalesce((d->>'destaque')::boolean,false),x=(d->>'x')::int,y=(d->>'y')::int
      where id = nid;
    end if;
  elsif tabela = 'avisos' then
    if nid is null then insert into avisos(titulo,texto,autor) values (d->>'titulo',d->>'texto',d->>'autor') returning id into nid;
    else update avisos set titulo=d->>'titulo',texto=d->>'texto',autor=d->>'autor' where id = nid; end if;
  elsif tabela = 'contatos' then
    if nid is null then insert into contatos(tipo,titulo,sub,valor,ordem) values (d->>'tipo',d->>'titulo',d->>'sub',d->>'valor',coalesce((d->>'ordem')::int,0)) returning id into nid;
    else update contatos set tipo=d->>'tipo',titulo=d->>'titulo',sub=d->>'sub',valor=d->>'valor',ordem=coalesce((d->>'ordem')::int,0) where id = nid; end if;
  else raise exception 'tabela invalida'; end if;
  return nid;
end $$;

create or replace function public.admin_apagar(senha text, tabela text, aid bigint) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if not admin_ok(senha) then return false; end if;
  if tabela = 'ads' then update ads set ativo = false where id = aid;
  elsif tabela = 'vizinhos' then delete from vizinhos where id = aid;
  elsif tabela = 'avisos' then delete from avisos where id = aid;
  elsif tabela = 'contatos' then delete from contatos where id = aid;
  else raise exception 'tabela invalida'; end if;
  return true;
end $$;

select 'seguranca ok' as resultado;
