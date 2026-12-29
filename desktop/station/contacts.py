from . import signing as sig


class Contacts:
    def __init__(self, db):
        self.db = db
        self.key = None
        db.execute(
            "create table if not exists identity (id integer primary key check(id=1), card text, encrypted blob)"
        )
        db.execute(
            "create table if not exists contacts (pk text primary key, name text, revoked integer)"
        )

    def info(self):
        row = self.db.execute("select card from identity").fetchone()
        result = dict(
            unlocked=self.key is not None,
            contacts=[
                dict(c) for c in self.db.execute("select * from contacts order by name")
            ],
        )
        if row:
            pk, name = sig.read_card(row[0])
            result.update(name=name, code=row[0], pk=pk.hex(), image=sig.qr(row[0]))
        return result

    def act(self, action, name="", password="", code="", pk=""):
        if action == "create":
            if self.db.execute("select 1 from identity").fetchone():
                raise ValueError("An identity already exists.")
            key, data = sig.create(name, password)
            self.db.execute(
                "insert into identity values(1,?,?)", (sig.card(key, name), data)
            )
            self.key = key
        elif action == "replace":
            if code != "REPLACE":
                raise ValueError("Confirm replacement first.")
            key, data = sig.create(name, password)
            self.retire(pk)
            self.db.execute(
                "update identity set card=?,encrypted=? where id=1",
                (sig.card(key, name), data),
            )
            self.key = key
        elif action == "unlock":
            row = self.db.execute("select card,encrypted from identity").fetchone()
            if not row:
                raise ValueError("Create an identity first.")
            key = sig.unlock(row[1], password)
            if sig.read_card(row[0])[0] != sig.public(key):
                raise ValueError("Key does not match.")
            self.key = key
        elif action == "lock":
            self.key = None
        elif action in ("preview", "confirm"):
            raw, name = sig.read_card(code)
            if action == "preview":
                return dict(pk=raw.hex(), name=name)
            if raw.hex() != pk:
                raise ValueError("Check this contact again.")
            if self.db.execute("select 1 from contacts where pk=?", (pk,)).fetchone():
                raise ValueError("Key already known or revoked.")
            self.db.execute("insert into contacts values(?,?,0)", (pk, name))
        elif action == "revoke":
            self.db.execute("update contacts set revoked=1 where pk=?", (pk,))
        elif action != "list":
            raise ValueError("Unknown action.")
        return self.info()

    def retire(self, pk):
        row = self.db.execute("select card from identity").fetchone()
        if not row or self.key is not None:
            raise ValueError("Lock signing and confirm replacement first.")
        old, old_name = sig.read_card(row[0])
        if old.hex() != pk:
            raise ValueError("Identity changed. Reopen Contacts.")
        if self.db.execute(
            """select 1 from entries where signer=? and delivery='Sending'
            union select 1 from checks where pk=? and state='Sending'
            union select 1 from roles where pk=? and state='Sending'""",
            (pk, pk, pk),
        ).fetchone():
            raise ValueError("Wait until the pending send finishes.")
        self.db.execute("insert or replace into contacts values(?,?,1)", (pk, old_name))
        self.db.execute(
            "update entries set delivery='Canceled' where signer=? and delivery in ('Queued','Approved','Stale','Uncertain','Refused')",
            (pk,),
        )
        for table in ("checks", "roles"):
            self.db.execute(
                f"update {table} set state='Canceled' where pk=? and state in ('Queued','Stale','Uncertain','Refused')",
                (pk,),
            )
