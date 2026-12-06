-- ============================================================
-- 06-dic-2026 · Fotos de perfil (avatares 3D)
-- Las imágenes están en la carpeta /avatares de la app. Aquí solo se asigna cada una a su usuario
-- y se evita que entrar con Google reemplace el avatar elegido por la foto de Google.
-- ============================================================

update public.usuarios set avatar_url = '/avatares/nieves.webp'       where nombre = 'NIEVES';
update public.usuarios set avatar_url = '/avatares/jose-antonio.webp' where nombre = 'José Antonio';
update public.usuarios set avatar_url = '/avatares/mama.webp'         where nombre = 'Katy';
update public.usuarios set avatar_url = '/avatares/jose.webp'         where nombre = 'Administrador Refrimar';

-- login_google: la foto de Google solo se usa si el usuario no tiene un avatar propio
do $$
declare d text;
begin
    d := pg_get_functiondef('public.login_google()'::regprocedure);
    if position('update usuarios set avatar_url = v_avatar where id = u.id;' in d) > 0 then
        d := replace(d, 'update usuarios set avatar_url = v_avatar where id = u.id;',
                        'update usuarios set avatar_url = v_avatar where id = u.id and (avatar_url is null or avatar_url not like ''/avatares/%'');');
        execute d;
    end if;
end $$;

insert into public.migraciones_aplicadas (nombre, descripcion, version_app)
values ('2026-12-06-avatares', 'Avatares 3D de los usuarios; Google no los reemplaza', 'v3.9.41')
on conflict (nombre) do nothing;

-- Ya no trabajan en la tienda (o no usan el sistema): se desactivan, NO se borran (su historial queda)
update public.usuarios set activo = false where nombre in ('Fran', 'Javier', 'Damián');
