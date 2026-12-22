-- Removes transcripts from lecture notes ALREADY shared with a class.
-- Run AFTER fix_2026_12_transcripts_board_export.sql, on purpose, once.
--
-- Whoever shared each lecture still has the full notes and transcript on
-- their own phone; only the server copy changes. Phones that already
-- downloaded a lecture keep what they have. No notification is sent.
--
-- Step 1, look first. Run only this SELECT and read the list:
select l.id, s.name as subject, l.lecture_date, l.title, l.author_name,
       length(l.notes_markdown) as chars_now,
       length(public.without_transcript(l.notes_markdown)) as chars_after
from public.lecture_posts l
join public.class_subjects s on s.id = l.subject_id
where l.notes_markdown is distinct from public.without_transcript(l.notes_markdown)
order by l.lecture_date;

-- Step 2, when the list looks right, select the two lines below (without
-- the leading "-- ") and run them. The trigger from the fix file does the
-- cutting.
-- update public.lecture_posts set notes_markdown = notes_markdown
-- where notes_markdown is distinct from public.without_transcript(notes_markdown);
