{-# LANGUAGE NoImplicitPrelude #-}

-- | Validated model names shared by prepared operations and direct codecs.
-- Use 'mkModel' for the wire identifier, then choose a suitable server and model.
module Ollama.Model (Model, mkModel, modelText) where

import Data.Char (isSpace)
import Data.Text (Text)
import qualified Data.Text as Text (all)
import Prelude (Eq, Maybe (Just, Nothing), Show, otherwise)

-- | A model identifier whose original spelling is preserved.
newtype Model = Model Text
  deriving (Eq, Show)

-- | Reject empty and whitespace-only identifiers. Preserve all characters
-- in accepted identifiers.
mkModel :: Text -> Maybe Model
mkModel value
  | Text.all isSpace value = Nothing
  | otherwise = Just (Model value)

-- | Read the original model identifier.
modelText :: Model -> Text
modelText (Model value) = value
